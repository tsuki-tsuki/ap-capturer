import Foundation
import Darwin

struct PluginStatus: Decodable {
    let appId: UInt32?
    let serverIPv4: String?
    let enabled: Bool
    let relaying: Bool
    let inventory: Bool
    let notice: String
    let summary: String?
}

struct PluginClient {
    let identity: ProcessIdentity

    private static func directoryPath() throws -> String {
        var temp = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &temp, temp.count) > 0 else { throw CaptureError.invalidConfiguration }
        return String(cString: temp) + "ap-capture-\(getuid())"
    }

    private func socketPath() throws -> String {
        guard identity.auditToken.count == 32 else { throw CaptureError.invalidProcess }
        let version = identity.auditToken.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
        return try Self.directoryPath() + "/\(identity.pid)-\(version).sock"
    }

    static func discoverGame() throws -> (client: PluginClient, status: PluginStatus) {
        let directory = try directoryPath()
        var info = stat()
        guard lstat(directory, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid(), (info.st_mode & 0o777) == 0o700 else { throw gameNotReady() }
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory)
        var matches: [(PluginClient, PluginStatus)] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        for name in entries.sorted() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw NSError(domain: "APCapture", code: 5, userInfo: [NSLocalizedDescriptionKey:
                    "Game discovery timed out. Close extra AP Capture/game instances and try again."])
            }
            guard name.hasSuffix(".sock") else { continue }
            let parts = name.dropLast(5).split(separator: "-")
            guard parts.count == 2, let pid = Int32(parts[0]), pid > 0, let version = UInt32(parts[1]),
                  name == "\(pid)-\(version).sock" else { continue }
            var socketInfo = stat()
            guard lstat(directory + "/" + name, &socketInfo) == 0,
                  (socketInfo.st_mode & S_IFMT) == S_IFSOCK, socketInfo.st_uid == getuid(),
                  (socketInfo.st_mode & 0o777) == 0o600,
                  let identity = try? ProcessIdentity.inspect(pid: pid), identity.uid == getuid(),
                  identity.auditToken.count == 32 else { continue }
            let currentVersion = identity.auditToken.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self) }
            guard currentVersion == version else { continue }
            let client = Self(identity: identity)
            guard let data = try? client.request(4),
                  let status = try? JSONDecoder().decode(PluginStatus.self, from: data),
                  status.appId != nil, status.appId == CaptureTarget.appID else { continue }
            matches.append((client, status))
            if matches.count > 1 {
                throw NSError(domain: "APCapture", code: 4, userInfo: [NSLocalizedDescriptionKey:
                    "More than one Azur Promilia game is running. Close the extra game and try Start listener again."])
            }
        }
        guard let match = matches.first else { throw gameNotReady() }
        return (match.0, match.1)
    }

    private static func gameNotReady() -> Error {
        NSError(domain: "APCapture", code: 3, userInfo: [NSLocalizedDescriptionKey:
            "Start Azur Promilia through its enabled NotProton shortcut first. Restart the game after updating the capture plugin."])
    }

    func request(_ command: UInt32, payload: Data = Data()) throws -> Data {
        guard identity.isCurrent, payload.count <= 512 else { throw CaptureError.invalidProcess }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CaptureError.relayFailed }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0), noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(try socketPath().utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw CaptureError.invalidConfiguration }
        withUnsafeMutableBytes(of: &address.sun_path) { target in target.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            throw NSError(domain: "APCapture", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Plugin not available for this process. Enable the local plugin for Azur Promilia, restart the game, and click Start listener again."])
        }
        var uid: uid_t = 0, gid: gid_t = 0, token = audit_token_t()
        var tokenSize = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(),
              getsockopt(fd, 0, LOCAL_PEERTOKEN, &token, &tokenSize) == 0,
              tokenSize == MemoryLayout<audit_token_t>.size else { throw CaptureError.invalidProcess }
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        guard identity.matches(auditToken: tokenData) else { throw CaptureError.invalidProcess }
        var header = Data()
        for word in [command, UInt32(payload.count)] { var value = word.bigEndian; withUnsafeBytes(of: &value) { header.append(contentsOf: $0) } }
        try writeAll(fd, header + payload)
        let replyHeader = try readAll(fd, 8)
        let status = replyHeader.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) }
        let count = replyHeader.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
        guard count <= 16 * 1024 * 1024 else { throw CaptureError.relayFailed }
        let reply = try readAll(fd, Int(count))
        guard status == 0 else {
            throw NSError(domain: "APCapture", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "Request refused. For Start, close the previous game connection first; for Export, wait for inventory data."])
        }
        return reply
    }
    private func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw CaptureError.relayFailed }; offset += n
            }
        }
    }
    private func readAll(_ fd: Int32, _ length: Int) throws -> Data {
        var data = Data(count: length)
        try data.withUnsafeMutableBytes { bytes in
            var offset = 0
            while offset < length {
                let n = read(fd, bytes.baseAddress!.advanced(by: offset), length - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw CaptureError.relayFailed }; offset += n
            }
        }
        return data
    }
}
