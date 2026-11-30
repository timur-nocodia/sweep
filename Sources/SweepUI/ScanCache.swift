import Foundation
import SweepCore

/// The last scan on disk. Stores only top-level items and the selection;
/// paths are sensitive, so the file is written with 0600 permissions.
struct CachedScan: Codable {
    static let currentSchema = 1

    struct Item: Codable {
        let ruleID: String
        let path: String
        let isDirectory: Bool
        let allocatedBytes: Int64
        let fileCount: Int
        let newestMTime: Date
        let identity: ItemIdentity
        let bundleIdentifier: String?

        init(_ item: ScanItem) {
            self.ruleID = item.ruleID
            self.path = item.url.path
            self.isDirectory = item.isDirectory
            self.allocatedBytes = item.allocatedBytes
            self.fileCount = item.fileCount
            self.newestMTime = item.newestMTime
            self.identity = item.identity
            self.bundleIdentifier = item.bundleIdentifier
        }

        var scanItem: ScanItem {
            ScanItem(
                ruleID: ruleID,
                url: URL(fileURLWithPath: path),
                isDirectory: isDirectory,
                allocatedBytes: allocatedBytes,
                fileCount: fileCount,
                newestMTime: newestMTime,
                identity: identity,
                bundleIdentifier: bundleIdentifier)
        }
    }

    let schema: Int
    let scannedAt: Date
    let duration: TimeInterval
    let scope: ScanScope
    let scannedRuleIDs: [String]
    let items: [Item]
    let warnings: [ScanWarning]
    let selection: [String]
}

enum ScanCache {
    static func make(
        report: ScanReport,
        scope: ScanScope,
        scannedRuleIDs: Set<String>,
        selection: Set<String>
    ) -> CachedScan {
        CachedScan(
            schema: CachedScan.currentSchema,
            scannedAt: report.startedAt,
            duration: report.duration,
            scope: scope,
            scannedRuleIDs: scannedRuleIDs.sorted(),
            items: report.items.map(CachedScan.Item.init),
            warnings: report.warnings,
            selection: selection.sorted())
    }

    static func load(from url: URL) -> CachedScan? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let cache = try? JSONDecoder().decode(CachedScan.self, from: data),
              cache.schema == CachedScan.currentSchema else {
            return nil
        }
        return cache
    }

    static func save(_ cache: CachedScan, to url: URL) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(cache)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // The cache is a convenience, not a source of truth: on failure we simply do not save it.
        }
    }
}
