import Foundation

private final class PacketBatch {
    var packets: [(Bool, Data)] = []
    var bytes = 0
}

private let receivePacket: @convention(c) (UnsafeMutableRawPointer?, UInt8, UnsafePointer<UInt8>?, Int) -> Int32 = { user, direction, bytes, count in
    guard let user, let bytes, count <= 65507 else { return -1 }
    let batch = Unmanaged<PacketBatch>.fromOpaque(user).takeUnretainedValue()
    guard batch.packets.count < 512, batch.bytes + count <= 2 * 1024 * 1024 else { return -1 }
    batch.bytes += count
    batch.packets.append((direction != 0, Data(bytes: bytes, count: count)))
    return 0
}

// All methods are called on the provider's serial queue; no Rust object crosses queues.
final class RustSession {
    private let engine: OpaquePointer
    init() throws {
        guard let engine = ap_engine_new() else { throw CaptureError.relayFailed }
        self.engine = engine
    }
    deinit { ap_engine_free(engine) }

    func push(_ data: Data, c2s: Bool) throws -> [(Bool, Data)] {
        let batch = PacketBatch()
        let result = data.withUnsafeBytes { bytes in
            ap_engine_push(engine, c2s ? 1 : 0, bytes.bindMemory(to: UInt8.self).baseAddress,
                           data.count, receivePacket, Unmanaged.passUnretained(batch).toOpaque())
        }
        guard result == 0 else { throw CaptureError.relayFailed }
        return batch.packets
    }
    func tick() throws -> [(Bool, Data)] {
        let batch = PacketBatch()
        guard ap_engine_tick(engine, receivePacket, Unmanaged.passUnretained(batch).toOpaque()) == 0 else {
            throw CaptureError.relayFailed
        }
        return batch.packets
    }
    func snapshot() -> Data? {
        let buffer = ap_engine_snapshot(engine)
        defer { ap_buffer_free(buffer) }
        guard let bytes = buffer.data, buffer.length > 0, buffer.length <= 16 * 1024 * 1024 else { return nil }
        return Data(bytes: bytes, count: buffer.length)
    }
}
