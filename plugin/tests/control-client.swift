import Foundation
import Darwin

@main struct ControlTest {
 static func main() throws {
    if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--ambiguous" {
        do { _ = try PluginClient.discoverGame(); fatalError("Must not choose between multiple game processes") }
        catch let error as NSError { precondition(error.code == 4) }
        print("Multiple game processes are refused instead of guessed")
        return
    }
    guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else { fatalError("PID required") }
    let identity = try ProcessIdentity.inspect(pid: pid)
    let selection = try PluginClient.discoverGame()
    precondition(selection.client.identity == identity)
    let client = selection.client
    var status = try JSONDecoder().decode(PluginStatus.self, from: client.request(4))
    precondition(!status.enabled && !status.relaying)
    _ = try client.request(1)
    status = try JSONDecoder().decode(PluginStatus.self, from: client.request(4))
    precondition(status.enabled && !status.relaying && status.appId == 424242)
    _ = try client.request(2)
    status = try JSONDecoder().decode(PluginStatus.self, from: client.request(4))
    precondition(!status.enabled && !status.relaying)
    print("Automatic game discovery and no-IP Start/Status/Stop passed")
 }
}
