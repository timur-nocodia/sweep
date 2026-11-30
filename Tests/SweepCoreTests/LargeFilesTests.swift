import Foundation
import Testing
@testable import SweepCore

@Suite("Large files")
struct LargeFilesTests {
    private func rule() -> Rule {
        Rule(
            id: "large-files", title: "Large", category: .files, risk: .caution,
            kind: .largeFiles,
            roots: ["~/Documents/**", "~/Downloads/**"],
            minAgeDays: 180, minSizeBytes: 8192, deletion: .trash, limit: 10)
    }

    private func scan(_ fixture: HomeFixture) async throws -> ScanReport {
        let policy = try fixture.policy()
        let engine = ScanEngine(policy: policy, clock: { Date() })
        var report: ScanReport?
        for try await event in engine.scan(rules: [rule()]) {
            if case .finished(let value) = event { report = value }
        }
        return try #require(report)
    }

    @Test("finds large files in report-only roots as well")
    func findsInReportOnlyRoots() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Documents/big.bin", bytes: 16_384, ageDays: 200)
        try fixture.file("Downloads/old.dmg", bytes: 16_384, ageDays: 200)
        try fixture.file("Documents/small.bin", bytes: 16, ageDays: 200)
        try fixture.file("Documents/new.bin", bytes: 16_384, ageDays: 1)

        let report = try await scan(fixture)
        let names = report.items.map(\.url.lastPathComponent).sorted()
        #expect(names == ["big.bin", "old.dmg"])
    }

    @Test("a large-files plan is forbidden by default")
    func planRequiresExplicitApproval() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Downloads/old.dmg", bytes: 16_384, ageDays: 200)

        let report = try await scan(fixture)
        let policy = try fixture.policy()
        #expect(throws: PlanError.policyDeniedAll) {
            try CleanPlanner().plan(
                items: report.items, rule: rule(), policy: policy, now: Date())
        }
    }

    @Test("explicit selection allows deletion from Documents and Desktop")
    func planApprovesUserRoots() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Documents/big.bin", bytes: 16_384, ageDays: 200)
        try fixture.file("Downloads/old.dmg", bytes: 16_384, ageDays: 200)

        let report = try await scan(fixture)
        let plan = try CleanPlanner().plan(
            items: report.items, rule: rule(), policy: try fixture.policy(),
            now: Date(), allowLargeFiles: true)

        #expect(plan.actions.map(\.item.url.lastPathComponent) == ["big.bin", "old.dmg"])
        #expect(plan.rejected.isEmpty)
    }

    @Test("Large Files deletes to Trash and can be undone")
    func cleanAndUndo() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let document = try fixture.file("Documents/big.bin", bytes: 16_384, ageDays: 200)
        let download = try fixture.file("Downloads/old.dmg", bytes: 16_384, ageDays: 200)

        let policy = try fixture.policy()
        let report = try await scan(fixture)
        let plan = try CleanPlanner().plan(
            items: report.items, rule: rule(), policy: policy,
            now: Date(), allowLargeFiles: true)
        let journal = try Journal(
            url: fixture.support.appendingPathComponent("Journal/journal.jsonl"))
        let trash = fixture.home.deletingLastPathComponent()
            .appendingPathComponent("trash", isDirectory: true)
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: FixtureTrash(root: trash),
            clock: { Date() })
        let runID = UUID()
        let cleanReport = await cleaner.clean(plan, runID: runID) { _ in }

        #expect(cleanReport.succeeded.count == 2)
        #expect(cleanReport.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: document.path))
        #expect(!FileManager.default.fileExists(atPath: download.path))

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.restored.count == 2)
        #expect(FileManager.default.fileExists(atPath: document.path))
        #expect(FileManager.default.fileExists(atPath: download.path))
    }
}
