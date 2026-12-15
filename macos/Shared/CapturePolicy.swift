import Foundation
import Darwin

struct ProcessIdentity: Codable, Equatable {
    let pid: Int32
    let uid: UInt32
    let executable: String
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let auditToken: Data

    static func inspect(pid: Int32) throws -> Self {
        guard pid > 0 else { throw CaptureError.invalidProcess }
        var port: mach_port_name_t = mach_task_self_
        if pid != getpid() {
            guard task_name_for_pid(mach_task_self_, pid, &port) == KERN_SUCCESS else { throw CaptureError.invalidProcess }
        }
        defer { if pid != getpid() { mach_port_deallocate(mach_task_self_, port) } }
        var token = audit_token_t()
        var count = mach_msg_type_number_t(MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &token) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(port, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw CaptureError.invalidProcess }
        let auditData = withUnsafeBytes(of: &token) { Data($0) }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            throw CaptureError.invalidProcess
        }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { throw CaptureError.invalidProcess }
        let identity = Self(pid: pid, uid: info.pbi_uid, executable: String(cString: path),
                    startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec, auditToken: auditData)
        guard identity.isCurrent else { throw CaptureError.invalidProcess }
        return identity
    }

    func matches(auditToken: Data?) -> Bool {
        guard let auditToken, auditToken == self.auditToken else { return false }
        return isCurrent
    }

    var isCurrent: Bool {
        // Kernel-issued token binds PID to an incarnation; pidpath_audittoken also
        // prevents PID recycling between receiving the flow and checking its path.
        let data = auditToken
        guard data.count == MemoryLayout<audit_token_t>.size else { return false }
        let words: [UInt32] = data.withUnsafeBytes { bytes in
            (0..<8).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
        }
        guard words[5] == UInt32(bitPattern: pid), words[1] == uid else { return false }
        var token = audit_token_t()
        _ = withUnsafeMutableBytes(of: &token) { data.copyBytes(to: $0) }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0,
              String(cString: path) == executable else { return false }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == uid, info.pbi_start_tvsec == startSeconds,
              info.pbi_start_tvusec == startMicroseconds else { return false }
        return true
    }
}

enum CaptureError: LocalizedError {
    case invalidProcess, invalidServers, invalidConfiguration, relayFailed, noInventory
    var errorDescription: String? {
        switch self {
        case .invalidProcess: return "Cannot verify the selected process. Select the game's current macOS PID."
        case .invalidServers: return "Enter 1–16 explicit game-server IPv4 addresses (no names, networks, or wildcards)."
        case .invalidConfiguration: return "Capture configuration is missing or invalid."
        case .relayFailed: return "The game relay stopped. Return to the title screen and log in again."
        case .noInventory: return "No inventory has arrived. Start capture before logging in."
        }
    }
}

struct CapturePolicy: Codable {
    static let port = "32001"
    let process: ProcessIdentity
    let servers: [String]

    init(process: ProcessIdentity, servers: [String]) throws {
        guard (1...16).contains(servers.count), Set(servers).count == servers.count,
              servers.allSatisfy(Self.isAllowedIPv4) else { throw CaptureError.invalidServers }
        self.process = process
        self.servers = servers
    }

    static func isAllowedIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ part in
            guard let n = UInt8(part) else { return false }; return String(n) == part
        }), let first = UInt8(parts[0]), first != 0, first != 127, first < 224,
           !(parts[0] == "169" && parts[1] == "254"), value != "255.255.255.255" else { return false }
        return true
    }

    func allows(host: String, port: String, auditToken: Data?) -> Bool {
        port == Self.port && servers.contains(host) && process.matches(auditToken: auditToken)
    }

    static func decode(_ data: Data) throws -> Self {
        let p = try JSONDecoder().decode(Self.self, from: data)
        guard p.process.pid > 0, p.process.executable.hasPrefix("/"),
              p.process.startSeconds > 0, p.process.auditToken.count == 32 else { throw CaptureError.invalidConfiguration }
        return try Self(process: p.process, servers: p.servers)
    }
}
