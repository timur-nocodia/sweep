import Foundation
import Testing
@testable import SweepCore

@Suite("ScanEngine: home fixture")
struct ScanEngineTests {
    private func collect(
        engine: ScanEngine, rules: [Rule]
    ) async throws -> ScanReport {
        var report: ScanReport?
        for try await event in engine.scan(rules: rules) {
            if case .finished(let value) = event { report = value }
        }
        return try #require(report)
    }

    @Test("fresh caches and small downloads are filtered out, Trash passes")
    func filters() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        try fixture.file("Library/Caches/app1/cache.db", bytes: 4096, ageDays: 3)
        try fixture.file("Library/Logs/app.log", bytes: 2048, ageDays: 3)
        try fixture.file("Downloads/old.zip", bytes: 1024, ageDays: 90)
        try fixture.file(".Trash/removed.txt", bytes: 512, ageDays: 1)
        try fixture.age("Library/Caches", days: 3)
        try fixture.age("Library/Logs", days: 3)
        try fixture.age("Downloads", days: 90)
        try fixture.age(".Trash", days: 1)
        try fixture.file("Library/Caches/app2/data.bin", bytes: 4096, ageDays: 0)

        let rules = try fixture.catalogRules()
        let engine = ScanEngine(policy: try fixture.policy())
        let report = try await collect(engine: engine, rules: rules)
        let caches = report.items(ruleID: "user-caches").map(\.url.lastPathComponent)
        #expect(caches.contains("app1"))
        #expect(!caches.contains("app2"))
        #expect(report.warnings.contains {
            $0.code == .tooRecentSkipped && $0.path.hasSuffix("/app2")
        })

        #expect(report.items(ruleID: "user-logs").count == 1)
        #expect(report.warnings.contains { $0.code == .tooSmallSkipped })
        #expect(report.items(ruleID: "trash").map(\.url.lastPathComponent) == ["removed.txt"])
    }

    @Test("items are sorted by rule and path")
    func ordering() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/zeta/f", bytes: 1024, ageDays: 3)
        try fixture.file("Library/Caches/alpha/f", bytes: 1024, ageDays: 3)
        try fixture.file("Library/Logs/a.log", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)
        try fixture.age("Library/Logs", days: 3)

        let engine = ScanEngine(policy: try fixture.policy())
        let report = try await collect(engine: engine, rules: try fixture.catalogRules())

        let keys = report.items.map { "\($0.ruleID):\($0.url.path)" }
        #expect(keys == keys.sorted())
    }

    @Test("hardlink between items is counted once")
    func hardlinkDedup() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let first = try fixture.file("Library/Caches/hl1/f.bin", bytes: 8192, ageDays: 3)
        try fixture.hardlink("Library/Caches/hl2/f.bin", to: first)
        try fixture.age("Library/Caches", days: 3)

        let engine = ScanEngine(policy: try fixture.policy())
        let report = try await collect(engine: engine, rules: try fixture.catalogRules())

        let hl = report.items(ruleID: "user-caches").filter {
            $0.url.lastPathComponent.hasPrefix("hl")
        }
        #expect(hl.count == 2)
        #expect(hl.reduce(0) { $0 + $1.allocatedBytes } == 8192)
    }

    @Test("cancellation yields no partial result")
    func cancellation() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        for index in 0..<20 {
            try fixture.file("Library/Caches/app\(index)/f", bytes: 1024, ageDays: 3)
        }
        try fixture.age("Library/Caches", days: 3)

        let stream = ScanEngine(policy: try fixture.policy()).scan(rules: try fixture.catalogRules())
        let consumer = Task<ScanReport?, Never> {
            do {
                for try await event in stream {
                    if case .finished(let report) = event { return report }
                }
            } catch {
                return nil
            }
            return nil
        }
        consumer.cancel()
        let result = await consumer.value
        #expect(result == nil)
    }
}
