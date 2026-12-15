import Foundation
import Network
import NetworkExtension

final class UDPRelay {
    let id = UUID()
    private let flow: NEAppProxyUDPFlow
    private let endpoint: Network.NWEndpoint
    private let queue: DispatchQueue
    private let connection: NWConnection
    private var engine: RustSession?
    private var stopped = false
    private var opened = false
    private var lastActivity = ProcessInfo.processInfo.systemUptime
    private var outgoing: [Data] = []
    private var incoming: [Data] = []
    private var sendingOut = false
    private var sendingIn = false
    private var queuedBytes = 0
    private let onSnapshot: (UUID, Data) -> Void
    private let onClose: (UUID, Bool) -> Void

    init(flow: NEAppProxyUDPFlow, endpoint: Network.NWEndpoint, queue: DispatchQueue,
         onSnapshot: @escaping (UUID, Data) -> Void, onClose: @escaping (UUID, Bool) -> Void) throws {
        self.flow = flow; self.endpoint = endpoint; self.queue = queue
        self.onSnapshot = onSnapshot; self.onClose = onClose
        self.engine = try RustSession()
        // Never copy game metadata onto relay connections: they must remain
        // extension-owned so process policy cannot select the relay itself.
        self.connection = NWConnection(to: endpoint, using: .udp)
    }

    func start() {
        guard !stopped else { return }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready:
                guard !self.opened else { return }
                self.opened = true
                self.flow.open(withLocalFlowEndpoint: nil) { [weak self] error in
                    guard let self else { return }
                    self.queue.async {
                        guard !self.stopped else { return }
                        if error != nil { self.stop(failed: true); return }
                        self.readClient(); self.readServer()
                    }
                }
            case .failed, .cancelled: self.stop(failed: true)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func tick() {
        guard !stopped else { return }
        guard ProcessInfo.processInfo.systemUptime - lastActivity < 120 else { stop(failed: true); return }
        do { if let engine { try enqueue(engine.tick()) } }
        catch { stop(failed: true) }
    }

    func stop(failed: Bool = false) {
        guard !stopped else { return }
        stopped = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        let error: Error? = failed ? CaptureError.relayFailed : nil
        flow.closeReadWithError(error); flow.closeWriteWithError(error)
        outgoing.removeAll(); incoming.removeAll(); queuedBytes = 0
        engine = nil
        onClose(id, failed)
    }

    private func readClient() {
        guard !stopped else { return }
        flow.readDatagrams { [weak self] datagrams, error in
            guard let self else { return }
            self.queue.async {
                guard !self.stopped else { return }
                guard error == nil, let datagrams, !datagrams.isEmpty else { self.stop(failed: error != nil); return }
                // An unconnected UDP socket can change destinations after admission.
                // Check the entire batch's endpoint metadata before decoding any data.
                guard datagrams.count <= 256,
                      datagrams.allSatisfy({ $0.1 == self.endpoint }),
                      datagrams.reduce(0, { $0 + $1.0.count }) <= 2 * 1024 * 1024 else {
                    self.stop(failed: true); return
                }
                do {
                    for (data, _) in datagrams { try self.process(data, c2s: true) }
                    self.readClient()
                } catch { self.stop(failed: true) }
            }
        }
    }

    private func readServer() {
        guard !stopped else { return }
        connection.receiveMessage { [weak self] data, _, _, error in
            guard let self, !self.stopped else { return }
            guard error == nil else { self.stop(failed: true); return }
            do {
                if let data { try self.process(data, c2s: false) }
                self.readServer()
            } catch { self.stop(failed: true) }
        }
    }

    private func process(_ data: Data, c2s: Bool) throws {
        guard let engine else { throw CaptureError.relayFailed }
        lastActivity = ProcessInfo.processInfo.systemUptime
        try enqueue(engine.push(data, c2s: c2s))
        if let snapshot = engine.snapshot() { onSnapshot(id, snapshot) }
    }

    private func enqueue(_ packets: [(Bool, Data)]) throws {
        for (c2s, data) in packets {
            guard outgoing.count + incoming.count < 512,
                  queuedBytes + data.count <= 2 * 1024 * 1024 else { throw CaptureError.relayFailed }
            queuedBytes += data.count
            if c2s { outgoing.append(data) } else { incoming.append(data) }
        }
        sendOut(); sendIn()
    }

    private func sendOut() {
        guard !stopped, !sendingOut, !outgoing.isEmpty else { return }
        sendingOut = true
        let data = outgoing.removeFirst()
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self, !self.stopped else { return }
            self.queuedBytes -= data.count; self.sendingOut = false
            if error != nil { self.stop(failed: true) } else { self.sendOut() }
        })
    }
    private func sendIn() {
        guard !stopped, !sendingIn, !incoming.isEmpty else { return }
        sendingIn = true
        let data = incoming.removeFirst()
        flow.writeDatagrams([(data, endpoint)]) { [weak self] error in
            guard let self else { return }
            self.queue.async {
                guard !self.stopped else { return }
                self.queuedBytes -= data.count; self.sendingIn = false
                if error != nil { self.stop(failed: true) } else { self.sendIn() }
            }
        }
    }
}
