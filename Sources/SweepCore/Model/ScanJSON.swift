import Foundation

/// Stable JSON representation of a scan report (`sweepctl scan --json`).
public struct ScanJSON: Encodable, Sendable {
    public struct RuleJSON: Encodable, Sendable {
        public struct ItemJSON: Encodable, Sendable {
            public let path: String
            public let bytes: Int64
            public let fileCount: Int
            public let newestMtime: String
        }
        public let id: String
        public let risk: String
        public let bytes: Int64
        public let fileCount: Int
        public let items: [ItemJSON]
    }

    public struct WarningJSON: Encodable, Sendable {
        public let rule: String
        public let path: String
        public let code: String
    }

    public let schema = 1
    public let startedAt: String
    public let durationMs: Int
    public let state: String
    public let rules: [RuleJSON]
    public let warnings: [WarningJSON]
}

public enum ScanJSONBuilder {
    public static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    public static func build(rules: [Rule], report: ScanReport) -> ScanJSON {
        let grouped = rules.map { rule -> ScanJSON.RuleJSON in
            let items = report.items(ruleID: rule.id)
            return ScanJSON.RuleJSON(
                id: rule.id,
                risk: rule.risk.rawValue,
                bytes: items.reduce(0) { $0 + $1.allocatedBytes },
                fileCount: items.reduce(0) { $0 + $1.fileCount },
                items: items.map { item in
                    ScanJSON.RuleJSON.ItemJSON(
                        path: item.url.path,
                        bytes: item.allocatedBytes,
                        fileCount: item.fileCount,
                        newestMtime: iso(item.newestMTime))
                })
        }
        return ScanJSON(
            startedAt: iso(report.startedAt),
            durationMs: Int(report.duration * 1000),
            state: report.state.rawValue,
            rules: grouped,
            warnings: report.warnings.map {
                ScanJSON.WarningJSON(rule: $0.ruleID, path: $0.path, code: $0.code.rawValue)
            })
    }

    public static func encode(_ payload: ScanJSON) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return (try? encoder.encode(payload)) ?? Data()
    }
}
