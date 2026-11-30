import Foundation
import Testing
@testable import SweepCore

@Suite("Scan determinism")
struct DeterminismTests {
    private func snapshot(_ policy: PathPolicy, _ rules: [Rule]) async throws -> [String] {
        let engine = ScanEngine(policy: policy)
        var report: ScanReport?
        for try await event in engine.scan(rules: rules) {
            if case .finished(let value) = event { report = value }
        }
        let value = try #require(report)
        return value.items.map { "\($0.ruleID)|\($0.url.path)|\($0.allocatedBytes)|\($0.fileCount)" }
    }

    @Test("two runs produce the same result")
    func stableAcrossRuns() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        for index in 0..<5 {
            try fixture.file("Library/Caches/app\(index)/f.bin", bytes: 2048 + index, ageDays: 3)
        }
        try fixture.file("Library/Logs/a.log", bytes: 1024, ageDays: 3)
        try fixture.age("Library", days: 3)

        let policy = try fixture.policy()
        let rules = try fixture.catalogRules()
        let first = try await snapshot(policy, rules)
        let second = try await snapshot(policy, rules)
        #expect(first == second)
        #expect(!first.isEmpty)
    }

    @Test("a disabled rule does not affect other items")
    func ruleFilterIsolation() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f.bin", bytes: 2048, ageDays: 3)
        try fixture.file("Library/Logs/a.log", bytes: 1024, ageDays: 3)
        try fixture.age("Library", days: 3)

        let policy = try fixture.policy()
        let rules = try fixture.catalogRules()
        let caches = try #require(rules.first { $0.id == "user-caches" })
        let logs = try #require(rules.first { $0.id == "user-logs" })

        let onlyLogs = try await snapshot(policy, [logs])
        let both = try await snapshot(policy, [caches, logs])
        #expect(onlyLogs.allSatisfy { $0.hasPrefix("user-logs|") })
        #expect(both.contains { $0.hasPrefix("user-caches|") })
        #expect(Set(onlyLogs).isSubset(of: Set(both)))
    }
}
