import Foundation
import Darwin

func runBridgeTests() throws {
    let engine = try RustSession()
    for direction in [false, true] {
        for data in [Data(), Data("a synthetic UDP datagram".utf8), Data(repeating: 0, count: 65507)] {
            let packets = try engine.push(data, c2s: direction)
            expect(packets.count == 1 && packets[0].0 == direction && packets[0].1 == data, "Swift/Rust ABI preserves datagrams")
        }
    }
    do { _ = try engine.push(Data(repeating: 0, count: 65508), c2s: true); fatalError("oversize must fail") }
    catch CaptureError.relayFailed { }
    expect(engine.snapshot() == nil, "no inventory before bag messages")
    let tick = try engine.tick()
    expect(tick.isEmpty, "idle tick produces no packets")
    print("Swift/Rust bridge tests passed")
}

private func testSocket() throws -> Int32 {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { throw CaptureError.relayFailed }
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard result == 0 else { close(fd); throw CaptureError.relayFailed }
    return fd
}
private func addressOf(_ fd: Int32) -> sockaddr_in {
    var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let result = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
    }
    expect(result == 0, "getsockname")
    return address
}
private func sendPacket(_ data: Data, fd: Int32, to address: sockaddr_in) {
    var address = address
    let count = data.withUnsafeBytes { bytes in
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }
    expect(count == data.count, "UDP send")
}
private func receivePacket(_ fd: Int32) -> Data {
    var bytes = [UInt8](repeating: 0, count: 65536)
    let count = recv(fd, &bytes, bytes.count, 0)
    expect(count >= 0, "UDP receive within timeout")
    return Data(bytes.prefix(count))
}
func runLocalUDPTest() throws {
    let client = try testSocket(), server = try testSocket()
    defer { close(client); close(server) }
    let engine = try RustSession(), payload = Data("synthetic local UDP roundtrip".utf8)
    for (direction, packet) in try engine.push(payload, c2s: true) {
        expect(direction, "client output direction")
        sendPacket(packet, fd: client, to: addressOf(server))
    }
    let received = receivePacket(server)
    for (direction, packet) in try engine.push(received, c2s: false) {
        expect(!direction, "server output direction")
        sendPacket(packet, fd: server, to: addressOf(client))
    }
    expect(receivePacket(client) == payload, "local UDP roundtrip through native Rust ABI")
    print("Local UDP bridge test passed (does not activate Network Extension)")
}
