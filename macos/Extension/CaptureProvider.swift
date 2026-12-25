import Foundation
import Network
import NetworkExtension

@objc(CaptureProvider)
final class CaptureProvider: NETransparentProxyProvider, NEAppProxyUDPFlowHandling {
    private let work = DispatchQueue(label: "ap.capture.provider")
    private var generation = UUID()
    private var policy: CapturePolicy?
    private var relays: [UUID: UDPRelay] = [:]
    private var timer: DispatchSourceTimer?
    private let inventory = InventorySession()
    private var notice = "Waiting for a fresh game login."
    private var startedAt = ProcessInfo.processInfo.systemUptime
    private var lastHeartbeat = ProcessInfo.processInfo.systemUptime

    override func startProxy(options: [String: Any]?, completionHandler: @escaping (Error?) -> Void) {
        work.async { [self] in
            let startGeneration = UUID()
            self.generation = startGeneration
            do {
                guard let config = (self.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration,
                      let data = config["policy"] as? Data,
                      let nonce = config["captureNonce"] as? String,
                      (options?["captureNonce"] as? String) == nonce, nonce.count >= 32 else { throw CaptureError.invalidConfiguration }
                let policy = try CapturePolicy.decode(data)
                guard policy.process.isCurrent else { throw CaptureError.invalidProcess }
                let settings = NETransparentProxyNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
                settings.includedNetworkRules = policy.servers.map {
                    NENetworkRule(destinationNetworkEndpoint: .hostPort(host: .ipv4(IPv4Address($0)!), port: 32001),
                                  prefix: 32, protocol: .UDP)
                }
                settings.excludedNetworkRules = []
                self.setTunnelNetworkSettings(settings) { error in
                    self.work.async {
                        guard self.generation == startGeneration else { completionHandler(CaptureError.invalidConfiguration); return }
                        guard error == nil else { completionHandler(error); return }
                        self.policy = policy; self.startedAt = ProcessInfo.processInfo.systemUptime; self.lastHeartbeat = self.startedAt
                        let timer = DispatchSource.makeTimerSource(queue: self.work)
                        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
                        timer.setEventHandler { [weak self] in self?.tick() }
                        self.timer = timer; timer.resume()
                        completionHandler(nil)
                    }
                }
            } catch { completionHandler(error) }
        }
    }

    // All other protocols and flows remain direct; do not open/read them.
    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool { false }

    func handleNewUDPFlow(_ flow: NEAppProxyUDPFlow, initialRemoteFlowEndpoint endpoint: Network.NWEndpoint) -> Bool {
        work.sync {
            guard let policy, case let .hostPort(host, port) = endpoint,
                  case let .ipv4(ip) = host,
                  policy.allows(host: ip.debugDescription, port: String(port.rawValue),
                                auditToken: flow.metaData.sourceAppAuditToken),
                  relays.isEmpty else { return false }
            do {
                let relay = try UDPRelay(flow: flow, endpoint: endpoint, queue: work,
                    onSnapshot: { [weak self] id, data in self?.inventory.update(data, from: id) },
                    onClose: { [weak self] id, failed in
                        self?.relays.removeValue(forKey: id)
                        self?.inventory.end(id)
                        if failed { self?.notice = "Relay stopped; return to title and log in again." }
                    })
                guard inventory.begin(relay.id) else { return false }
                relays[relay.id] = relay
                work.async { relay.start() }
                notice = "Relaying the selected game connection."
                return true
            } catch { notice = "Could not create a game relay."; return false }
        }
    }

    private func tick() {
        guard let policy else { return }
        guard ProcessInfo.processInfo.systemUptime - startedAt < 1800,
              ProcessInfo.processInfo.systemUptime - lastHeartbeat < 15,
              policy.process.isCurrent else {
            finish(); cancelProxyWithError(nil); return
        }
        for relay in Array(relays.values) { relay.tick() }
    }

    private func finish() {
        generation = UUID()
        policy = nil; timer?.cancel(); timer = nil
        for relay in Array(relays.values) { relay.stop() }
        relays.removeAll(); inventory.clear()
    }
    override func stopProxy(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        work.async { self.finish(); completionHandler() }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        work.async {
            guard messageData.count <= 1024,
                  let request = try? JSONDecoder().decode(ControlRequest.self, from: messageData) else {
                completionHandler?(nil); return
            }
            var reply = ControlReply(activeFlows: self.relays.count, notice: self.notice)
            switch request.command {
            case "status": self.lastHeartbeat = ProcessInfo.processInfo.systemUptime
            case "export":
                reply.exportBytes = self.inventory.prepareDownload()
            case "chunk":
                reply.chunk = self.inventory.chunk(at: request.offset)
            case "release": self.inventory.releaseDownload()
            default: completionHandler?(nil); return
            }
            completionHandler?(try? JSONEncoder().encode(reply))
        }
    }
}
