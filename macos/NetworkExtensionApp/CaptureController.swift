import AppKit
import Combine
import NetworkExtension
import SystemExtensions

@MainActor
final class CaptureController: NSObject, ObservableObject, @preconcurrency OSSystemExtensionRequestDelegate {
    @Published var pidText = ""
    @Published var serversText = ""
    @Published var processDescription = "Select the game's macOS PID, not Steam or the launcher."
    @Published var notice = "Capture is stopped."
    @Published var running = false
    @Published var busy = false
    @Published var activeFlows = 0
    private var inspected: ProcessIdentity?
    private var manager: NETransparentProxyManager?
    private var poller: Timer?
    private var statusObserver: NSObjectProtocol?
    private var polling = false

    var extensionID: String { Bundle.main.bundleIdentifier! + ".proxy" }

    func inspectProcess() {
        do {
            guard let pid = Int32(pidText) else { throw CaptureError.invalidProcess }
            let identity = try ProcessIdentity.inspect(pid: pid)
            guard identity.uid == getuid() else { throw CaptureError.invalidProcess }
            inspected = identity
            // Show the command line for deliberate process selection. It is never
            // sent to the extension or persisted/logged.
            let command = Process()
            command.executableURL = URL(fileURLWithPath: "/bin/ps")
            command.arguments = ["-p", String(pid), "-o", "command="]
            let pipe = Pipe(); command.standardOutput = pipe; command.standardError = FileHandle.nullDevice
            try command.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            command.waitUntilExit()
            processDescription = "PID \(pid) · \(identity.executable)\n" + (String(data: output, encoding: .utf8) ?? "")
            notice = "Verify that this command is Azur Promilia before starting."
        } catch { inspected = nil; notice = error.localizedDescription }
    }

    func installExtension() {
        guard signedForCapture else { notice = signingHelp; return }
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: extensionID, queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
        notice = "Requesting extension activation…"
    }

    private var signedForCapture: Bool {
        let ext = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions/\(extensionID).systemextension/Contents/embedded.provisionprofile")
        return FileManager.default.fileExists(atPath: ext.path)
    }
    private var signingHelp: String {
        "This build needs Developer ID signing and Network Extension provisioning. See README.macos.md."
    }

    func start() {
        guard !busy, !running else { return }
        guard signedForCapture else { notice = signingHelp; return }
        busy = true
        Task { [self] in
            defer { busy = false }
            do {
                guard let inspected, String(inspected.pid) == pidText,
                      try ProcessIdentity.inspect(pid: inspected.pid) == inspected else { throw CaptureError.invalidProcess }
                let servers = serversText.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
                let policy = try CapturePolicy(process: inspected, servers: servers)
                let managers = try await NETransparentProxyManager.loadAllFromPreferences()
                let manager = managers.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == extensionID
                }) ?? NETransparentProxyManager()
                let config = NETunnelProviderProtocol()
                config.providerBundleIdentifier = extensionID
                config.serverAddress = "AP Capture (local game relay)"
                let nonce = UUID().uuidString
                config.providerConfiguration = ["policy": try JSONEncoder().encode(policy), "captureNonce": nonce]
                manager.protocolConfiguration = config
                manager.localizedDescription = "AP Capture — selected game UDP 32001"
                manager.isEnabled = true
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
                self.manager = manager
                observeStatus(manager)
                try manager.connection.startVPNTunnel(options: ["captureNonce": nonce as NSString])
                notice = "Starting capture. Wait for Connected, then return to title and log in."
                poller?.invalidate()
                poller = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    Task { @MainActor in await self?.pollStatus() }
                }
            } catch { notice = error.localizedDescription }
        }
    }

    private func observeStatus(_ manager: NETransparentProxyManager) {
        if let statusObserver { NotificationCenter.default.removeObserver(statusObserver) }
        statusObserver = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange,
                                                               object: manager.connection, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard let connection = self.manager?.connection else { return }
                let status = connection.status
                self.running = status == .connected || status == .connecting || status == .reasserting
                if status == .connected { self.notice = "Connected. Return to title and log in to capture inventory." }
                if status == .disconnected || status == .invalid {
                    self.poller?.invalidate(); self.poller = nil; self.activeFlows = 0
                    self.notice = "Capture stopped. A relayed game session needs a fresh login."
                }
            }
        }
    }

    func stop() {
        poller?.invalidate(); poller = nil
        manager?.connection.stopVPNTunnel()
        if let manager {
            manager.isEnabled = false
            manager.saveToPreferences { _ in }
        }
        running = false; activeFlows = 0
        notice = "Stopping capture. Return to title before starting again."
    }

    private func send(_ request: ControlRequest) async throws -> ControlReply {
        guard let session = manager?.connection as? NETunnelProviderSession else { throw CaptureError.invalidConfiguration }
        let requestData = try JSONEncoder().encode(request)
        return try await withCheckedThrowingContinuation { continuation in
            do {
                try session.sendProviderMessage(requestData) { reply in
                    guard let reply, let decoded = try? JSONDecoder().decode(ControlReply.self, from: reply) else {
                        continuation.resume(throwing: CaptureError.relayFailed); return
                    }
                    continuation.resume(returning: decoded)
                }
            } catch { continuation.resume(throwing: error) }
        }
    }

    private func pollStatus() async {
        guard manager?.connection.status == .connected, !polling else { return }
        polling = true; defer { polling = false }
        do {
            let reply = try await send(ControlRequest(command: "status"))
            activeFlows = reply.activeFlows; notice = reply.notice
        } catch { notice = error.localizedDescription }
    }

    func exportJSON() {
        guard !busy else { return }
        busy = true
        Task { [self] in
            defer { busy = false }
            do {
                let start = try await send(ControlRequest(command: "export"))
                guard (1...16 * 1024 * 1024).contains(start.exportBytes) else { throw CaptureError.noInventory }
                var data = Data()
                while data.count < start.exportBytes {
                    let reply = try await send(ControlRequest(command: "chunk", offset: data.count))
                    guard let chunk = reply.chunk, !chunk.isEmpty,
                          chunk.count <= 24 * 1024, data.count + chunk.count <= start.exportBytes else { throw CaptureError.relayFailed }
                    data.append(chunk)
                }
                _ = try await send(ControlRequest(command: "release"))
                _ = try JSONSerialization.jsonObject(with: data)
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "kibo.json"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try data.write(to: url, options: [.atomic])
                notice = "Inventory exported to \(url.lastPathComponent)."
            } catch { notice = error.localizedDescription }
        }
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        notice = "Approve AP Capture in System Settings → General → Login Items & Extensions → Network Extensions."
    }
    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        notice = result == .completed ? "Extension activated. Inspect the game process, then Start." : "Extension activation requires a restart."
    }
    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) { notice = error.localizedDescription }
}
