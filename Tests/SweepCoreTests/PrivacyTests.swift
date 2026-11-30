import Foundation
import Testing
@testable import SweepCore

private struct StubBrowserActivity: BrowserActivityChecking {
    let running: Set<String>

    init(_ running: Set<String> = []) {
        self.running = running
    }

    func isRunning(bundleIdentifiers: [String]) -> Bool {
        !running.isDisjoint(with: bundleIdentifiers)
    }
}

@Suite("Privacy")
struct PrivacyTests {
    private func privacyRules(_ fixture: HomeFixture) throws -> [Rule] {
        try fixture.catalogRules().filter { $0.kind == .privacy }
    }

    private func rule(_ id: String, _ fixture: HomeFixture) throws -> Rule {
        let rules = try fixture.catalogRules()
        return try #require(rules.first { $0.id == id })
    }

    private func scan(policy: PathPolicy, rules: [Rule]) async throws -> ScanReport {
        let engine = ScanEngine(policy: policy, clock: { Date() })
        var report: ScanReport?
        for try await event in engine.scan(rules: rules) {
            if case .finished(let value) = event { report = value }
        }
        return try #require(report)
    }

    @Test("finds history and cookies, fresh files are not filtered out")
    func scansPrivacyFiles() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        let safari = try fixture.file("Library/Safari/History.db", bytes: 4096, ageDays: 0)
        let safariCookies = try fixture.file(
            "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
            bytes: 1024, ageDays: 0)
        let chrome = try fixture.file(
            "Library/Application Support/Google/Chrome/Default/History",
            bytes: 8192, ageDays: 0)
        let firefox = try fixture.file(
            "Library/Application Support/Firefox/Profiles/abc.default/places.sqlite",
            bytes: 8192, ageDays: 0)

        let report = try await scan(
            policy: try fixture.policy(), rules: try privacyRules(fixture))
        let paths = Set(report.items.map(\.url.path))

        #expect(paths == Set([safari.path, safariCookies.path, chrome.path, firefox.path]))
        // Missing sidecars and unused browsers must not emit rootMissing noise.
        #expect(!report.warnings.contains { $0.code == .rootMissing })
    }

    @Test("no Safari access — blockedByTCC, not a crash")
    func safariDeniedIsTCC() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let safariRule = try rule("safari-privacy", fixture)

        _ = try fixture.file("Library/Safari/History.db", bytes: 4096, ageDays: 2)
        let safariDirectory = fixture.url("Library/Safari")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000], ofItemAtPath: safariDirectory.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: safariDirectory.path)
        }

        let report = try await scan(policy: try fixture.policy(), rules: [safariRule])

        #expect(report.items.isEmpty)
        #expect(report.warnings.contains {
            $0.code == .blockedByTCC && $0.path.hasSuffix("/Library/Safari/History.db")
        })
    }

    @Test("running Safari blocks the plan, Chrome does not")
    func runningBrowserBlocksPlan() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let safariRule = try rule("safari-privacy", fixture)
        let chromeRule = try rule("chrome-privacy", fixture)

        _ = try fixture.file("Library/Safari/History.db", bytes: 4096, ageDays: 1)
        _ = try fixture.file(
            "Library/Application Support/Google/Chrome/Default/History",
            bytes: 4096, ageDays: 1)

        let policy = try fixture.policy()
        let report = try await scan(policy: policy, rules: [safariRule, chromeRule])
        let safariItems = report.items.filter { $0.ruleID == safariRule.id }
        let chromeItems = report.items.filter { $0.ruleID == chromeRule.id }

        let planner = CleanPlanner(
            browserActivity: StubBrowserActivity(["com.apple.Safari"]))
        #expect(throws: PlanError.browserRunning("Safari")) {
            try planner.plan(
                items: safariItems, rule: safariRule, policy: policy, now: Date())
        }
        let chromePlan = try planner.plan(
            items: chromeItems, rule: chromeRule, policy: policy, now: Date())
        #expect(chromePlan.mode == .permanent)
        #expect(chromePlan.actions.count == 1)
    }

    @Test("Cleaner leaves files and journal untouched when a browser is running")
    func cleanerAbortsWhenBrowserRuns() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let privacyRule = try rule("safari-privacy", fixture)
        let history = try fixture.file("Library/Safari/History.db", bytes: 4096, ageDays: 1)

        let policy = try fixture.policy()
        let report = try await scan(policy: policy, rules: [privacyRule])
        let plan = try CleanPlanner(browserActivity: StubBrowserActivity()).plan(
            items: report.items, rule: privacyRule, policy: policy, now: Date())

        let journal = try Journal(
            url: fixture.support.appendingPathComponent("Journal/journal.jsonl"))
        let trash = fixture.home.deletingLastPathComponent()
            .appendingPathComponent("trash", isDirectory: true)
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: FixtureTrash(root: trash),
            clock: { Date() },
            browserActivity: StubBrowserActivity(["com.apple.Safari"]))
        let cleanReport = await cleaner.clean(plan, runID: UUID()) { _ in }

        #expect(cleanReport.abortedReason == "browserRunning")
        #expect(cleanReport.succeeded.isEmpty)
        #expect(FileManager.default.fileExists(atPath: history.path))
        #expect(try journal.runs().isEmpty)
    }

    @Test("closed browser — permanent deletion without undo")
    func closedBrowserDeletesPermanently() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let privacyRule = try rule("safari-privacy", fixture)
        let history = try fixture.file("Library/Safari/History.db", bytes: 4096, ageDays: 1)

        let policy = try fixture.policy()
        let report = try await scan(policy: policy, rules: [privacyRule])
        let plan = try CleanPlanner(browserActivity: StubBrowserActivity()).plan(
            items: report.items, rule: privacyRule, policy: policy, now: Date())

        let journal = try Journal(
            url: fixture.support.appendingPathComponent("Journal/journal.jsonl"))
        let trash = fixture.home.deletingLastPathComponent()
            .appendingPathComponent("trash", isDirectory: true)
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: FixtureTrash(root: trash),
            clock: { Date() },
            browserActivity: StubBrowserActivity())
        let runID = UUID()
        let cleanReport = await cleaner.clean(plan, runID: runID) { _ in }

        #expect(cleanReport.mode == .permanent)
        #expect(cleanReport.succeeded.count == 1)
        #expect(cleanReport.deletedBytes >= 4096)
        #expect(!FileManager.default.fileExists(atPath: history.path))

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.restored.isEmpty)
        #expect(undo.permanent.map(\.path) == [history.path])
    }
}
