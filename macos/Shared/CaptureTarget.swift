import Foundation

// The bundle contains only the configured shortcut ID. Native and Windows paths
// remain confined to the plugin's compiled admission policy.
enum CaptureTarget {
    static var appID: UInt32? {
        guard let url = Bundle.main.url(forResource: "CaptureTarget", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(Configuration.self, from: data),
              config.appId != 0 else { return nil }
        return config.appId
    }
    private struct Configuration: Decodable { let appId: UInt32 }
}
