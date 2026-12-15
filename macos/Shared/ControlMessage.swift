import Foundation

struct ControlRequest: Codable {
    let command: String
    var offset: Int = 0
}
struct ControlReply: Codable {
    var activeFlows = 0
    var notice = ""
    var exportBytes = 0
    var chunk: Data? = nil
}
