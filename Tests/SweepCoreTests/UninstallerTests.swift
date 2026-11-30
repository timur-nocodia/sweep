import Foundation
import Testing
@testable import SweepCore

@Suite("Uninstaller")
struct UninstallerTests {
    private func rule(_ fixture: HomeFixture) throws -> Rule {
        let rules = try fixture.catalogRules()
        return try #require(rules.first { $0.id == "uninstaller" })
    }

    private func scan(policy: PathPolicy, rule: Rule) async throws -> ScanReport {
        let engine = ScanEngine(policy: policy, clock: { Date() })
        var report: ScanReport?
        for try await event in engine.scan(rules: [rule]) {
            if case .finished(let value) = event { report = value }
        }
        return try #require(report)
    }

    @Test("finds the .app and leftovers by CFBundleIdentifier")
    func findsAppAndLeftovers() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        _ = try fixture.systemApp("Applications/Demo.app", bundleID: "com.example.demo")
        _ = try fixture.app("Applications/Local.app", bundleID: "com.example.local")

        for relative in [
            "Library/Application Support/com.example.demo/prefs.db",
            "Library/Caches/com.example.demo/cache.db",
            "Library/Preferences/com.example.demo.plist",
            "Library/Containers/com.example.demo/Data/data.db",
            "Library/Group Containers/TEAMID.com.example.demo/shared.db",
            "Library/LaunchAgents/com.example.demo.helper.plist",
        ] {
            try fixture.file(relative, bytes: 4096, ageDays: 3)
        }
        // A foreign bundle id must not stick to Demo.
        try fixture.file("Library/Caches/com.example.other/cache.db", bytes: 4096, ageDays: 3)

        try fixture.systemFile("Library/LaunchDaemons/com.example.demo.helper.plist", bytes: 512)
        try fixture.systemFile("Library/PrivilegedHelperTools/com.example.demo.helper", bytes: 512)

        let rule = try rule(fixture)
        let policy = try fixture.policy()
        let report = try await scan(policy: policy, rule: rule)
        let demo = report.items.filter { $0.bundleIdentifier == "com.example.demo" }
        let paths = demo.map(\.url.path)

        #expect(demo.count == 9)
        #expect(paths.contains { $0.hasSuffix("/Applications/Demo.app") })
        #expect(paths.contains { $0.hasSuffix("/Library/Application Support/com.example.demo") })
        #expect(paths.contains { $0.hasSuffix("/Library/Caches/com.example.demo") })
        #expect(paths.contains { $0.hasSuffix("/Library/Preferences/com.example.demo.plist") })
        #expect(paths.contains { $0.hasSuffix("/Library/Containers/com.example.demo") })
        #expect(paths.contains { $0.hasSuffix("/Library/Group Containers/TEAMID.com.example.demo") })
        #expect(paths.contains { $0.hasSuffix("/Library/LaunchAgents/com.example.demo.helper.plist") })
        #expect(paths.contains { $0.hasSuffix("/Library/LaunchDaemons/com.example.demo.helper.plist") })
        #expect(paths.contains { $0.hasSuffix("/Library/PrivilegedHelperTools/com.example.demo.helper") })
        #expect(!report.items.contains { $0.url.path.contains("com.example.other") })
        #expect(report.items.contains { $0.bundleIdentifier == "com.example.local" })
    }

    @Test("root leftovers are shown but not included in the plan")
    func rootLeftoversAreReportOnly() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        let app = try fixture.app("Applications/Demo.app", bundleID: "com.example.demo")
        let daemon = try fixture.systemFile(
            "Library/LaunchDaemons/com.example.demo.helper.plist", bytes: 512)

        let rule = try rule(fixture)
        let policy = try fixture.policy()
        let report = try await scan(policy: policy, rule: rule)
        let daemonItem = try #require(report.items.first { $0.url.path == daemon.path })

        #expect(policy.verdict(
            for: daemonItem.url, rule: rule, newestMTime: daemonItem.newestMTime,
            now: Date(), mode: .reportOnly) == .allowed)
        #expect(policy.verdict(
            for: daemonItem.url, rule: rule, newestMTime: daemonItem.newestMTime,
            now: Date(), mode: .deletable) == .denied(.outsideAllowlist))

        let plan = try CleanPlanner().plan(
            items: report.items, rule: rule, policy: policy, now: Date())
        #expect(plan.actions.map(\.item.url.path) == [app.path])
        #expect(plan.rejected.map(\.path) == [daemon.path])

        let journal = try Journal(url: fixture.support.appendingPathComponent("Journal/journal.jsonl"))
        let trash = fixture.home.deletingLastPathComponent()
            .appendingPathComponent("trash", isDirectory: true)
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: FixtureTrash(root: trash), clock: { Date() })
        let cleanReport = await cleaner.clean(plan, runID: UUID()) { _ in }

        #expect(cleanReport.succeeded.count == 1)
        #expect(!FileManager.default.fileExists(atPath: app.path))
        #expect(FileManager.default.fileExists(atPath: daemon.path))
    }

    @Test("deleting the app and leftovers can be undone")
    func cleanAndUndo() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        let app = try fixture.app("Applications/Demo.app", bundleID: "com.example.demo")
        try fixture.file("Library/Caches/com.example.demo/cache.db", bytes: 4096, ageDays: 3)
        let cached = fixture.url("Library/Caches/com.example.demo")
        let rule = try rule(fixture)
        let policy = try fixture.policy()
        let report = try await scan(policy: policy, rule: rule)

        #expect(report.items.count == 2)
        let plan = try CleanPlanner().plan(
            items: report.items, rule: rule, policy: policy, now: Date())
        #expect(plan.actions.count == 2)

        let journal = try Journal(url: fixture.support.appendingPathComponent("Journal/journal.jsonl"))
        let trash = fixture.home.deletingLastPathComponent()
            .appendingPathComponent("trash", isDirectory: true)
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: FixtureTrash(root: trash), clock: { Date() })
        let runID = UUID()
        let cleanReport = await cleaner.clean(plan, runID: runID) { _ in }

        #expect(cleanReport.succeeded.count == 2)
        #expect(cleanReport.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: app.path))
        #expect(!FileManager.default.fileExists(atPath: cached.path))

        let undo = await UndoService(journal: journal).undo(runID: runID)
        #expect(undo.restored.count == 2)
        #expect(FileManager.default.fileExists(atPath: app.path))
        #expect(FileManager.default.fileExists(atPath: cached.path))
    }

    @Test("bundle scan reports progress with the current path")
    func progressPath() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let app = try fixture.app("Applications/Demo.app", bundleID: "com.example.demo")

        var events: [ScanProgress] = []
        _ = BundleScanner(policy: try fixture.policy(), now: Date()).scan(
            rule: try rule(fixture), registry: InodeRegistry()) { events.append($0) }

        #expect(events.contains { $0.currentPath == app.path })
        #expect(events.last?.currentPath == nil)
        #expect(events.last?.processedItems == 1)
    }

    @Test("without CFBundleIdentifier the .app is visible and leftovers are not searched")
    func missingBundleIdentifier() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        let app = fixture.url("Applications/NoID.app")
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleName": "NoID"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))

        let report = try await scan(policy: try fixture.policy(), rule: try rule(fixture))
        let item = try #require(report.items.first { $0.url.path == app.path })

        #expect(item.bundleIdentifier == nil)
        #expect(report.warnings.contains {
            $0.code == .missingBundleIdentifier && $0.path == app.path
        })
    }

    @Test("a bundle rule item without .app and bundle id is rejected")
    func rejectsForeignItem() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }

        let file = try fixture.file("Library/Caches/foreign/f", bytes: 1024, ageDays: 3)
        let item = ScanItem(
            ruleID: "uninstaller", url: file, isDirectory: false,
            allocatedBytes: 1024, fileCount: 1, newestMTime: Date(),
            identity: ItemIdentity(device: 1, inode: 1, mode: 0o100644))
        let uninstaller = try rule(fixture)
        let policy = try fixture.policy()

        #expect(throws: PlanError.invalidSelection) {
            try CleanPlanner().plan(
                items: [item], rule: uninstaller, policy: policy, now: Date())
        }
    }
}
