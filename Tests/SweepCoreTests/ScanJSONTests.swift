import Foundation
import Testing
@testable import SweepCore

@Suite("ScanJSON")
struct ScanJSONTests {
    @Test("stable snapshot: identical bytes with a fixed clock")
    func stableSnapshot() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f.bin", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let policy = try fixture.policy()
        let rule = try #require(try fixture.catalogRules().first { $0.id == "user-caches" })
        let engine = ScanEngine(policy: policy, clock: { fixed })

        var report: ScanReport?
        for try await event in engine.scan(rules: [rule]) {
            if case .finished(let value) = event { report = value }
        }
        let scan = try #require(report)

        let first = ScanJSONBuilder.encode(ScanJSONBuilder.build(rules: [rule], report: scan))
        let second = ScanJSONBuilder.encode(ScanJSONBuilder.build(rules: [rule], report: scan))
        #expect(first == second)

        let object = try #require(
            try JSONSerialization.jsonObject(with: first) as? [String: Any])
        #expect(object["schema"] as? Int == 1)
        #expect(object["state"] as? String == "complete")
        #expect(object["started_at"] as? String == "2027-01-15T08:00:00Z")

        let rules = try #require(object["rules"] as? [[String: Any]])
        #expect(rules.count == 1)
        #expect(rules[0]["id"] as? String == "user-caches")
        #expect(rules[0]["risk"] as? String == "safe")
        #expect(rules[0]["file_count"] as? Int == 1)

        let items = try #require(rules[0]["items"] as? [[String: Any]])
        #expect(items.count == 1)
        #expect(items[0]["bytes"] as? Int == 4096)
        #expect((items[0]["path"] as? String)?.hasSuffix("/Library/Caches/app1") == true)

        // keys are sorted: duration_ms comes before rules
        let text = String(decoding: first, as: UTF8.self)
        let durationIndex = try #require(text.range(of: "\"duration_ms\""))
        let rulesIndex = try #require(text.range(of: "\"rules\""))
        #expect(durationIndex.lowerBound < rulesIndex.lowerBound)
    }

    @Test("fixed clock does not make duration negative")
    func durationNonNegative() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f.bin", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let future = Date().addingTimeInterval(86_400 * 400)
        let engine = ScanEngine(policy: try fixture.policy(), clock: { future })
        var report: ScanReport?
        for try await event in engine.scan(rules: [try #require(fixture.catalogRules().first { $0.id == "user-caches" })]) {
            if case .finished(let value) = event { report = value }
        }
        let value = try #require(report)
        #expect(value.duration >= 0)
        #expect(value.duration < 60)
    }

    @Test("empty report remains valid JSON")
    func emptyReport() throws {
        let payload = ScanJSONBuilder.build(
            rules: [],
            report: ScanReport(
                startedAt: Date(timeIntervalSince1970: 0), duration: 0,
                items: [], warnings: [], state: .cancelled))
        let data = ScanJSONBuilder.encode(payload)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["state"] as? String == "cancelled")
    }
}
