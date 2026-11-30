import Foundation
import Testing
@testable import SweepCore

@Suite("Developer caches")
struct DevCachesTests {
    private func rule(_ fixture: HomeFixture) throws -> Rule {
        try #require(fixture.catalogRules().first { $0.id == "dev-caches" })
    }

    private func scan(policy: PathPolicy, rule: Rule) async throws -> ScanReport {
        let engine = ScanEngine(policy: policy, clock: { Date() })
        var report: ScanReport?
        for try await event in engine.scan(rules: [rule]) {
            if case .finished(let value) = event { report = value }
        }
        return try #require(report)
    }

    private func makeFixture() throws -> HomeFixture {
        let fixture = try HomeFixture()
        try fixture.file(".npm/_cacache/content/hash", bytes: 4096, ageDays: 3)
        try fixture.file(".gradle/caches/modules/file", bytes: 4096, ageDays: 3)
        try fixture.file("go/pkg/mod/cache/download/file", bytes: 4096, ageDays: 3)
        try fixture.file(".cargo/registry/cache/file", bytes: 4096, ageDays: 3)
        try fixture.file(
            "Library/Application Support/Code/Cache/file", bytes: 4096, ageDays: 3)
        // Not part of the rule: global Maven artifacts, npm config, and editor settings.
        try fixture.file(
            "Library/Application Support/Code/User/settings.json",
            bytes: 4096, ageDays: 3)
        try fixture.file(".m2/repository/local/file", bytes: 4096, ageDays: 3)
        try fixture.file(".npm/_config", bytes: 4096, ageDays: 3)
        for relative in [
            ".npm", ".gradle", "go", ".cargo", ".m2",
            "Library/Application Support/Code",
        ] {
            try fixture.age(relative, days: 3)
        }
        return fixture
    }

    @Test("finds only the listed dev caches")
    func findsOnlyKnownCaches() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let report = try await scan(
            policy: try fixture.policy(), rule: try rule(fixture))
        let paths = report.items.map(\.url.path)

        #expect(paths.count == 5)
        #expect(paths.contains { $0.hasSuffix("/.npm/_cacache") })
        #expect(paths.contains { $0.hasSuffix("/.gradle/caches") })
        #expect(paths.contains { $0.hasSuffix("/go/pkg/mod/cache/download") })
        #expect(paths.contains { $0.hasSuffix("/.cargo/registry/cache") })
        #expect(paths.contains { $0.hasSuffix("/Code/Cache") })
        #expect(!paths.contains { $0.contains("/.m2/") })
        #expect(!paths.contains { $0.hasSuffix("/.npm/_config") })
        #expect(!paths.contains { $0.hasSuffix("/Code/User/settings.json") })
    }

    @Test("dev caches go to Trash and are restored by undo")
    func cleanAndUndo() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let policy = try fixture.policy()
        let rule = try rule(fixture)
        let report = try await scan(policy: policy, rule: rule)
        let plan = try CleanPlanner().plan(
            items: report.items, rule: rule, policy: policy, now: Date())

        let journal = try Journal(
            url: fixture.support.appendingPathComponent("Journal/journal.jsonl"))
        let trash = fixture.home.deletingLastPathComponent()
            .appendingPathComponent("trash", isDirectory: true)
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: FixtureTrash(root: trash),
            clock: { Date() })
        let runID = UUID()
        let cleanReport = await cleaner.clean(plan, runID: runID) { _ in }

        #expect(cleanReport.succeeded.count == 5)
        #expect(cleanReport.failures.isEmpty)
        #expect(!FileManager.default.fileExists(
            atPath: fixture.url(".npm/_cacache").path))
        #expect(FileManager.default.fileExists(
            atPath: fixture.url(".npm/_config").path))
        #expect(FileManager.default.fileExists(
            atPath: fixture.url(".m2/repository/local").path))

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.restored.count == 5)
        #expect(FileManager.default.fileExists(
            atPath: fixture.url(".npm/_cacache").path))
    }
}
