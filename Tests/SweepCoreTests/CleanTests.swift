import Foundation
import Testing
@testable import SweepCore

private struct FailingJournal: Journaling {
    struct Boom: Error {}
    func begin(runID: UUID, entries: [JournalEntry]) throws { throw Boom() }
    func settle(runID: UUID, seq: Int, state: EntryState, trashPath: URL?) throws {}
    func reconcile(now: Date) throws -> [JournalEntry] { [] }
    func runs() throws -> [CleanRun] { [] }
    func entries(runID: UUID) throws -> [JournalEntry] { [] }
    func prune(keepRuns: Int, olderThan: TimeInterval, now: Date) throws {}
}

private func scan(policy: PathPolicy, rules: [Rule]) async throws -> ScanReport {
    let engine = ScanEngine(policy: policy)
    var report: ScanReport?
    for try await event in engine.scan(rules: rules) {
        if case .finished(let value) = event { report = value }
    }
    return try #require(report)
}

private func cachePlan(_ fixture: HomeFixture) async throws
    -> (plan: CleanPlan, rule: Rule, policy: PathPolicy) {
    let rules = try fixture.catalogRules()
    let rule = try #require(rules.first { $0.id == "user-caches" })
    let policy = try fixture.policy()
    let report = try await scan(policy: policy, rules: [rule])
    let plan = try CleanPlanner().plan(items: report.items, rule: rule, policy: policy, now: Date())
    return (plan, rule, policy)
}

@Suite("CleanPlanner")
struct CleanPlannerTests {
    @Test("empty selection is rejected")
    func empty() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let rule = Rule(id: "user-caches", title: "C", category: .system, risk: .safe,
                        kind: .glob, roots: ["~/Library/Caches/*"], deletion: .trash)
        #expect(throws: PlanError.emptySelection) {
            try CleanPlanner().plan(items: [], rule: rule, policy: try fixture.policy(), now: Date())
        }
    }

    @Test("mixing rules is rejected")
    func mixed() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app/f", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, rule, _) = try await cachePlan(fixture)
        var items = plan.actions.map(\.item)
        items[0] = ScanItem(
            ruleID: "user-logs", url: items[0].url, isDirectory: true,
            allocatedBytes: 1, fileCount: 1, newestMTime: items[0].newestMTime,
            identity: items[0].identity)

        #expect(throws: PlanError.mixedModes) {
            try CleanPlanner().plan(items: items, rule: rule, policy: try fixture.policy(), now: Date())
        }
    }

    @Test("plan is sorted and carries identities")
    func sorted() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/beta/f", bytes: 1024, ageDays: 3)
        try fixture.file("Library/Caches/alpha/f", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, _, _) = try await cachePlan(fixture)
        #expect(plan.actions.map(\.item.url.lastPathComponent) == ["alpha", "beta"])
        #expect(plan.mode == .trash)
        #expect(plan.actions.allSatisfy { $0.identity.inode != 0 })
    }
}

@Suite("Journal")
struct JournalTests {
    private func journal(_ fixture: HomeFixture) throws -> Journal {
        try Journal(url: fixture.home.appendingPathComponent("support/journal.jsonl"))
    }

    private func entry(_ runID: UUID, _ seq: Int, _ path: String, state: EntryState = .pending)
        -> JournalEntry {
        JournalEntry(
            runID: runID, seq: seq, ruleID: "user-caches", mode: .trash,
            sourcePath: path, trashPath: nil,
            identity: ItemIdentity(device: 1, inode: 1, mode: 0o40755),
            allocatedBytes: 10, state: state, createdAt: Date())
    }

    @Test("settle updates the entry")
    func settle() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let journal = try journal(fixture)
        let runID = UUID()
        try journal.begin(runID: runID, entries: [entry(runID, 1, "/tmp/a"), entry(runID, 2, "/tmp/b")])
        try journal.settle(runID: runID, seq: 1, state: .completed, trashPath: URL(fileURLWithPath: "/tmp/trash-a"))

        let entries = try journal.entries(runID: runID)
        #expect(entries.count == 2)
        #expect(entries[0].state == .completed)
        #expect(entries[0].trashPath == "/tmp/trash-a")
        #expect(entries[1].state == .pending)
    }

    @Test("reconcile: still present — aborted, gone — uncertain")
    func reconcile() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let journal = try journal(fixture)
        let runID = UUID()
        let exists = try fixture.file("Library/Caches/exists/f", ageDays: 3).path
        let gone = fixture.url("Library/Caches/gone/f").path
        try journal.begin(runID: runID, entries: [entry(runID, 1, exists), entry(runID, 2, gone)])

        _ = try journal.reconcile(now: Date())
        let entries = try journal.entries(runID: runID)
        #expect(entries[0].state == .aborted)
        #expect(entries[1].state == .uncertain)
    }

    @Test("prune keeps the latest runs")
    func prune() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let journal = try journal(fixture)
        for _ in 0..<3 {
            let runID = UUID()
            try journal.begin(runID: runID, entries: [entry(runID, 1, "/tmp/x")])
            Thread.sleep(forTimeInterval: 0.01)
        }
        try journal.prune(keepRuns: 2, olderThan: 30 * 86_400, now: Date())
        #expect(try journal.runs().count == 2)
    }
}

@Suite("Cleaner")
struct CleanerTests {
    @Test("moves to Trash and journals completed")
    func movesToTrash() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 4096, ageDays: 3)
        try fixture.file("Library/Caches/app2/f", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, rule, policy) = try await cachePlan(fixture)
        let journal = try Journal(url: fixture.home.appendingPathComponent("j.jsonl"))
        let trash = FixtureTrash(root: fixture.home.appendingPathComponent("TestTrash"))
        let cleaner = Cleaner(policy: policy, journal: journal, trashing: trash, clock: { Date() })

        let runID = UUID()
        let report = await cleaner.clean(plan, runID: runID) { _ in }

        #expect(report.succeeded.count == 2)
        #expect(report.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.url("Library/Caches/app1").path))
        let trashed = try FileManager.default.contentsOfDirectory(atPath: trash.root.path)
        #expect(trashed.count == 2)

        let entries = try journal.entries(runID: runID)
        #expect(entries.allSatisfy { $0.state == .completed })
        #expect(entries.allSatisfy { $0.trashPath != nil })
    }

    @Test("file swapped between plan and cleanup — identityChanged")
    func identityChanged() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, _, policy) = try await cachePlan(fixture)
        let journal = try Journal(url: fixture.home.appendingPathComponent("j.jsonl"))
        let trash = FixtureTrash(root: fixture.home.appendingPathComponent("TestTrash"))
        let cleaner = Cleaner(policy: policy, journal: journal, trashing: trash, clock: { Date() })

        // swap the item: delete it and create it again (different inode)
        let target = fixture.url("Library/Caches/app1")
        try FileManager.default.removeItem(at: target)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        let report = await cleaner.clean(plan, runID: UUID()) { _ in }
        #expect(report.succeeded.isEmpty)
        #expect(report.failures.first?.reason == .identityChanged)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test("a missing item does not block the rest")
    func notFoundDoesNotStopRun() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/aaa/f", bytes: 1024, ageDays: 3)
        try fixture.file("Library/Caches/bbb/f", bytes: 1024, ageDays: 3)
        try fixture.file("Library/Caches/ccc/f", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, _, policy) = try await cachePlan(fixture)
        let journal = try Journal(url: fixture.home.appendingPathComponent("j.jsonl"))
        let trash = FixtureTrash(root: fixture.home.appendingPathComponent("TestTrash"))
        let cleaner = Cleaner(policy: policy, journal: journal, trashing: trash, clock: { Date() })

        try FileManager.default.removeItem(at: fixture.url("Library/Caches/bbb"))

        let report = await cleaner.clean(plan, runID: UUID()) { _ in }
        #expect(report.succeeded.count == 2)
        #expect(report.failures.count == 1)
        #expect(report.failures.first?.reason == .identityChanged || report.failures.first?.reason == .notFound)
    }

    @Test("cancellation journals aborted and leaves files untouched")
    func cancellation() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 1024, ageDays: 3)
        try fixture.file("Library/Caches/app2/f", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, _, policy) = try await cachePlan(fixture)
        let journal = try Journal(url: fixture.home.appendingPathComponent("j.jsonl"))
        let cleaner = Cleaner(
            policy: policy, journal: journal,
            trashing: FixtureTrash(root: fixture.home.appendingPathComponent("TestTrash")),
            clock: { Date() }, isCancelled: { true })

        let runID = UUID()
        let report = await cleaner.clean(plan, runID: runID) { _ in }

        #expect(report.cancelled)
        #expect(report.succeeded.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fixture.url("Library/Caches/app1").path))
        let entries = try journal.entries(runID: runID)
        #expect(entries.allSatisfy { $0.state == .aborted })
    }

    @Test("journal failure aborts the run before moving anything")
    func journalFailureAborts() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 1024, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (plan, _, policy) = try await cachePlan(fixture)
        let cleaner = Cleaner(
            policy: policy, journal: FailingJournal(),
            trashing: FixtureTrash(root: fixture.home.appendingPathComponent("TestTrash")),
            clock: { Date() })

        let report = await cleaner.clean(plan, runID: UUID()) { _ in }
        #expect(report.abortedReason == "journal")
        #expect(report.succeeded.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fixture.url("Library/Caches/app1").path))
    }
}

@Suite("Undo")
struct UndoTests {
    private func cleanThenUndo(_ fixture: HomeFixture, ruleID: String = "user-caches") async throws
        -> (journal: Journal, runID: UUID, report: CleanReport, policy: PathPolicy, rule: Rule) {
        let rules = try fixture.catalogRules()
        let rule = try #require(rules.first { $0.id == ruleID })
        let policy = try fixture.policy()
        let scanned = try await scan(policy: policy, rules: [rule])
        let plan = try CleanPlanner().plan(items: scanned.items, rule: rule, policy: policy, now: Date())

        let journal = try Journal(url: fixture.home.appendingPathComponent("j.jsonl"))
        let trash = FixtureTrash(root: fixture.home.appendingPathComponent("TestTrash"))
        let cleaner = Cleaner(policy: policy, journal: journal, trashing: trash, clock: { Date() })
        let runID = UUID()
        let report = await cleaner.clean(plan, runID: runID) { _ in }
        return (journal, runID, report, policy, rule)
    }

    @Test("restores files after cleanup")
    func restores() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (journal, runID, report, _, _) = try await cleanThenUndo(fixture)
        #expect(report.succeeded.count == 1)

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.restored.count == 1)
        #expect(FileManager.default.fileExists(atPath: fixture.url("Library/Caches/app1").path))
    }

    @Test("conflict does not overwrite the file")
    func conflict() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (journal, runID, _, _, _) = try await cleanThenUndo(fixture)
        try FileManager.default.createDirectory(
            at: fixture.url("Library/Caches/app1"), withIntermediateDirectories: true)

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.restored.isEmpty)
        #expect(undo.conflicts.count == 1)
    }

    @Test("a missing Trash record — missingInTrash")
    func missing() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let (journal, runID, _, _, _) = try await cleanThenUndo(fixture)
        let trashRoot = fixture.home.appendingPathComponent("TestTrash")
        for name in try FileManager.default.contentsOfDirectory(atPath: trashRoot.path) {
            try FileManager.default.removeItem(at: trashRoot.appendingPathComponent(name))
        }

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.missingInTrash.count == 1)
        #expect(undo.restored.isEmpty)
    }

    @Test("permanent mode is marked permanent")
    func permanent() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file(".Trash/old.bin", bytes: 1024, ageDays: 1)

        let (journal, runID, report, _, _) = try await cleanThenUndo(fixture, ruleID: "trash")
        #expect(report.mode == .permanent)
        #expect(report.deletedBytes == report.succeeded.reduce(Int64(0)) { $0 + $1.allocatedBytes })

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.permanent.count == 1)
        #expect(undo.restored.isEmpty)
    }

    @Test("a damaged journal blocks undo")
    func damaged() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/app1/f", bytes: 4096, ageDays: 3)
        try fixture.age("Library/Caches", days: 3)

        let journalURL = fixture.home.appendingPathComponent("j.jsonl")
        let (journal, runID, _, _, _) = try await cleanThenUndo(fixture)
        let handle = try FileHandle(forWritingTo: journalURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n".utf8))
        try handle.close()

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.damagedLines > 0)
        #expect(undo.restored.isEmpty)
    }
}
