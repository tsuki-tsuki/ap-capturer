import AppKit
import Combine

@MainActor
final class CaptureController: ObservableObject {
    @Published var processDescription = "Azur Promilia is detected automatically when you start the listener."
    @Published var notice = "Return to the title screen, click Start listener, then log in."
    @Published var serverDescription = ""
    @Published var exportFeedback = ""
    @Published var sourceTitle = "No capture source"
    @Published var running = false
    @Published var busy = false
    @Published var activeFlows = 0
    @Published var hasInventory = false
    private var client: PluginClient?
    private var timer: Timer?
    private var pollingGeneration: UUID?
    private var generation = UUID()

    func start() {
        guard !busy, !running else { return }
        generation = UUID()
        let current = generation
        busy = true
        client = nil
        serverDescription = ""
        sourceTitle = "Live capture · UDP 32001"
        notice = "Finding Azur Promilia…"
        exportFeedback = ""
        Task { [self] in
            defer { busy = false }
            do {
                let selection = try await Task.detached { try PluginClient.discoverGame() }.value
                guard current == generation else { return }
                let selected = selection.client
                if !selection.status.enabled {
                    _ = try await Task.detached { try selected.request(1) }.value
                }
                guard current == generation else { return }
                client = selected
                processDescription = "Azur Promilia · PID \(selected.identity.pid)"
                running = true
                hasInventory = false
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    Task { @MainActor in await self?.refreshStatus() }
                }
                if let timer { RunLoop.main.add(timer, forMode: .modalPanel) }
                await refreshStatus()
            } catch {
                guard current == generation else { return }
                notice = error.localizedDescription
            }
        }
    }
    func stop() {
        generation = UUID()
        let current = generation
        timer?.invalidate(); timer = nil
        running = false; hasInventory = false; activeFlows = 0; serverDescription = ""
        guard let client else { return }
        busy = true
        Task {
            defer { busy = false }
            do { _ = try await Task.detached { try client.request(2) }.value; guard current == generation else { return }; running = false; hasInventory = false; activeFlows = 0; notice = "Capture stopped. Return to title before starting again." }
            catch { notice = error.localizedDescription }
        }
    }
    func terminate() {
        timer?.invalidate()
        // One bounded synchronous request during application termination; heartbeat
        // loss also ends capture if the app is killed before this completes.
        if let client { _ = try? client.request(2) }
    }
    private func refreshStatus() async {
        guard pollingGeneration != generation, let client else { return }
        let current = generation
        pollingGeneration = current
        defer { if pollingGeneration == current { pollingGeneration = nil } }
        do {
            let reply = try await Task.detached { try client.request(4) }.value
            guard current == generation else { return }
            let status = try JSONDecoder().decode(PluginStatus.self, from: reply)
            running = status.enabled; activeFlows = status.relaying ? 1 : 0
            hasInventory = status.inventory
            notice = status.inventory ? (status.summary ?? "Kibos received. Restart the game to enable detailed counts with the updated plugin.") :
                (status.relaying ? "Waiting for Kibos. Enter the world after logging in." : status.notice)
            serverDescription = status.serverIPv4.flatMap { $0.isEmpty ? nil : "Server: \($0):32001" } ?? ""
            if !running { timer?.invalidate(); timer = nil }
        } catch {
            guard current == generation else { return }
            notice = error.localizedDescription
            running = false; activeFlows = 0; hasInventory = false
            timer?.invalidate(); timer = nil
        }
    }
    private func inventoryJSON(from client: PluginClient) async throws -> Data {
        let data = try await Task.detached { try client.request(3) }.value
        let object = try JSONSerialization.jsonObject(with: data)
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }
    func copyJSON() {
        guard !busy, running, hasInventory, let client else { return }
        busy = true
        let current = generation
        Task {
            defer { busy = false }
            do {
                let data = try await inventoryJSON(from: client)
                guard current == generation, let text = String(data: data, encoding: .utf8) else { return }
                NSPasteboard.general.clearContents()
                guard NSPasteboard.general.setString(text, forType: .string) else {
                    throw NSError(domain: "APCapture", code: 6, userInfo: [NSLocalizedDescriptionKey: "Could not copy JSON to the clipboard."])
                }
                exportFeedback = "JSON copied to clipboard."
            } catch { exportFeedback = error.localizedDescription }
        }
    }
    func exportJSON() {
        guard !busy, running, hasInventory, let client else { return }
        busy = true
        let current = generation
        Task {
            defer { busy = false }
            do {
                let data = try await inventoryJSON(from: client)
                guard current == generation else { return }
                let panel = NSSavePanel(); panel.nameFieldStringValue = "kibo.json"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try data.write(to: url, options: .atomic)
                exportFeedback = "Inventory exported to \(url.lastPathComponent)."
            } catch { exportFeedback = error.localizedDescription }
        }
    }
}
