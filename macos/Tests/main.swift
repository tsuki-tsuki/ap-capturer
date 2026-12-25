import Foundation
import Darwin

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}
let identity = try ProcessIdentity.inspect(pid: getpid())
expect(identity.pid == getpid(), "inspect current PID")
let policy = try CapturePolicy(process: identity, servers: ["192.0.2.9"])
expect(!policy.allows(host: "192.0.2.9", port: "32001", auditToken: nil), "missing audit token must pass through")
expect(!policy.allows(host: "192.0.2.9", port: "32001", auditToken: Data(repeating: 0, count: 32)), "invalid identity must pass through")
expect(!policy.allows(host: "192.0.2.9", port: "443", auditToken: nil), "wrong port")
expect(!policy.allows(host: "192.0.2.10", port: "32001", auditToken: nil), "wrong server")
for invalid in ["0.0.0.0", "127.0.0.1", "224.0.0.1", "255.255.255.255", "169.254.1.1", "1.2.3.04", "1.2.3", "example.com", "::1", "1.2.3.4/24"] {
    expect(!CapturePolicy.isAllowedIPv4(invalid), "invalid address: \(invalid)")
}
for invalid in [[], ["0.0.0.0"], ["192.0.2.9", "192.0.2.9"], Array(repeating: "192.0.2.9", count: 17)] {
    do { _ = try CapturePolicy(process: identity, servers: invalid); fatalError("must reject invalid allowlist") }
    catch CaptureError.invalidServers { }
}
let roundTrip = try CapturePolicy.decode(JSONEncoder().encode(policy))
expect(roundTrip.servers == policy.servers && roundTrip.process == identity, "configuration round trip")
expect((try? ProcessIdentity.inspect(pid: -1)) == nil, "invalid PID")
print("Policy tests passed")
var token = audit_token_t()
var count = mach_msg_type_number_t(MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size)
let tokenResult = withUnsafeMutablePointer(to: &token) { pointer in
    pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
    }
}
expect(tokenResult == KERN_SUCCESS, "get current process audit token")
let tokenData = withUnsafeBytes(of: &token) { Data($0) }
expect(policy.allows(host: "192.0.2.9", port: "32001", auditToken: tokenData), "verified process can capture approved endpoint")
let stale = ProcessIdentity(pid: identity.pid, uid: identity.uid, executable: identity.executable,
                            startSeconds: identity.startSeconds + 1, startMicroseconds: identity.startMicroseconds, auditToken: identity.auditToken)
expect(!stale.matches(auditToken: tokenData), "PID reuse/start-time mismatch must reject")
var reusedToken = tokenData
reusedToken.withUnsafeMutableBytes { bytes in
    let old = bytes.loadUnaligned(fromByteOffset: 28, as: UInt32.self)
    bytes.storeBytes(of: old &+ 1, toByteOffset: 28, as: UInt32.self)
}
expect(!identity.matches(auditToken: reusedToken), "kernel PID version mismatch must reject")
print("Audit token tests passed")
let inventory = InventorySession()
let first = UUID(), second = UUID()
expect(inventory.begin(first), "first relay owns inventory")
inventory.update(Data([1, 2, 3]), from: first)
expect(inventory.prepareDownload() == 3, "snapshot available")
expect(!inventory.begin(second), "cannot mix independent relays")
inventory.update(Data([9]), from: second)
expect(inventory.latest == Data([1, 2, 3]), "foreign flow cannot replace inventory")
inventory.end(first)
expect(inventory.latest == nil && inventory.download == nil, "closed session clears all inventory")
expect(inventory.begin(second), "new relay can start")
inventory.update(Data([8]), from: first)
expect(inventory.prepareDownload() == 0, "old relay callback cannot restore stale inventory")
expect(inventory.chunk(at: -1) == nil, "negative offset rejected")
print("Inventory lifecycle tests passed")
if let fixture = ProcessInfo.processInfo.environment["AP_EXEC_FIXTURE"] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: fixture)
    let input = Pipe(), output = Pipe()
    process.standardInput = input; process.standardOutput = output
    try process.run()
    expect(output.fileHandleForReading.readData(ofLength: 1) == Data([66]), "fixture ready before exec")
    let before = try ProcessIdentity.inspect(pid: process.processIdentifier)
    try input.fileHandleForWriting.write(contentsOf: Data([1]))
    expect(output.fileHandleForReading.readData(ofLength: 1) == Data([65]), "fixture ready after exec")
    let after = try ProcessIdentity.inspect(pid: process.processIdentifier)
    expect(before.pid == after.pid && before.startSeconds == after.startSeconds && before.executable == after.executable,
           "regression must keep PID, start time and executable constant")
    expect(before.auditToken != after.auditToken, "exec changes audit version")
    expect(!before.matches(auditToken: after.auditToken), "exec-replaced process must not inherit capture selection")
    expect(after.matches(auditToken: after.auditToken), "new explicit selection is valid")
    try input.fileHandleForWriting.write(contentsOf: Data([1]))
    process.waitUntilExit()
    print("Same-PID exec regression passed")
}
try runBridgeTests()
if ProcessInfo.processInfo.environment["AP_CAPTURE_LOCAL_TESTS"] == "1" { try runLocalUDPTest() }
