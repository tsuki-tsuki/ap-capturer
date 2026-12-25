import Foundation

// Inventory is owned by exactly one live relay. A reconnect clears both the
// visible snapshot and any in-progress download; late callbacks cannot restore it.
final class InventorySession {
    private(set) var owner: UUID?
    private(set) var latest: Data?
    private(set) var download: Data?
    func begin(_ id: UUID) -> Bool {
        guard owner == nil else { return false }
        owner = id; latest = nil; download = nil
        return true
    }
    func update(_ data: Data, from id: UUID) {
        guard owner == id, data.count <= 16 * 1024 * 1024 else { return }
        latest = data
    }
    func end(_ id: UUID) {
        guard owner == id else { return }
        clear()
    }
    func clear() { owner = nil; latest = nil; download = nil }
    func prepareDownload() -> Int { download = latest; return download?.count ?? 0 }
    func chunk(at offset: Int) -> Data? {
        guard let download, offset >= 0, offset < download.count else { return nil }
        return download.subdata(in: offset..<min(download.count, offset + 24 * 1024))
    }
    func releaseDownload() { download = nil }
}
