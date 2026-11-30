import Foundation
import Testing
import SweepCore
@testable import SweepUI

private struct StubBrowserActivity: BrowserActivityChecking {
    let running: Set<String>

    init(_ running: Set<String> = []) {
        self.running = running
    }

    func isRunning(bundleIdentifiers: [String]) -> Bool {
        !running.isDisjoint(with: bundleIdentifiers)
    }
}

@MainActor
@Suite("AppState")
struct AppStateTests {
    private func makeHome() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepUITests-\(UUID().uuidString)/home", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return PathUtils.canonical(base)
    }

    private func makeAgedCache(_ home: URL, name: String) throws {
        let directory = home.appendingPathComponent("Library/Caches/\(name)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("cache.db")
        try Data(repeating: 0x41, count: 4096).write(to: file)
        let date = Date().addingTimeInterval(-3 * 86_400)
        for path in [directory.path, file.path] {
            try FileManager.default.setAttributes(
                [.modificationDate: date], ofItemAtPath: path)
        }
    }

    private func makeAgedFile(_ url: URL, bytes: Int = 1024) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-3 * 86_400)],
            ofItemAtPath: url.path)
    }

    @Test("overview: safe items are selected across sections and counted as one batch")
    func safeSelectionAcrossSections() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        let system = home.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        try makeAgedCache(home, name: "app1")
        try makeAgedFile(home.appendingPathComponent("Library/Logs/old.log"))

        let state = AppState(
            paths: .fixture(home: home), systemRoot: system,
            browserActivity: StubBrowserActivity())
        await state.load()
        await state.scan(scope: .all)

        #expect(state.sidebarSelection == .overview)
        state.clearSelection()
        #expect(state.selection.isEmpty)
        #expect(state.selectedSectionCount == 0)
        #expect(!state.hasAllSafeSelected)

        state.selectSafeItems()
        #expect(state.hasAllSafeSelected)
        let caches = try #require(state.rule(for: "user-caches"))
        let logs = try #require(state.rule(for: "user-logs"))
        #expect(state.selectedItems(for: caches).count == 1)
        #expect(state.selectedItems(for: logs).count == 1)
        #expect(state.selectedSectionCount == 2)
        #expect(state.selectedBytes > 0)
        #expect(state.selectedBytes(mode: .trash) == state.selectedBytes)
        #expect(state.selectedBytes(mode: .permanent) == 0)
    }

    @Test("last scan and selection are restored after relaunch")
    func restoresCachedScan() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        let system = home.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        try makeAgedCache(home, name: "app1")
        try makeAgedFile(home.appendingPathComponent("Library/Logs/old.log"))

        let paths = AppPaths.fixture(home: home)
        let first = AppState(
            paths: paths, systemRoot: system,
            browserActivity: StubBrowserActivity())
        await first.load()
        await first.scan(scope: .all)

        let firstReport = try #require(first.scanReport)
        let firstSelection = first.selection
        let firstScanned = first.scannedRuleIDs
        let cacheURL = home.appendingPathComponent(
            "Library/Application Support/Sweep/Scan/scan.json")
        #expect(FileManager.default.fileExists(atPath: cacheURL.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: cacheURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let second = AppState(
            paths: paths, systemRoot: system,
            browserActivity: StubBrowserActivity())
        await second.load()

        #expect(second.phase == .results)
        #expect(second.sidebarSelection == .overview)
        #expect(second.scanScope == first.scanScope)
        #expect(second.scanReport?.items.map(\.id) == firstReport.items.map(\.id))
        #expect(second.scannedRuleIDs == firstScanned)
        #expect(second.selection == firstSelection)
        #expect(second.canClean)
        let restoredAt = try #require(second.scanReport?.startedAt)
        #expect(abs(restoredAt.timeIntervalSince(firstReport.startedAt)) < 0.001)
    }

    @Test("overview: findings breakdown by category")
    func categoryUsage() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        let system = home.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        try makeAgedCache(home, name: "app1")
        try makeAgedFile(home.appendingPathComponent("Library/Logs/old.log"))

        let state = AppState(
            paths: .fixture(home: home), systemRoot: system,
            browserActivity: StubBrowserActivity())
        await state.load()
        await state.scan(scope: .all)

        let usage = state.categoryUsage
        #expect(usage.contains { $0.category == .system && $0.bytes > 0 })
        #expect(usage.reduce(0) { $0 + $1.bytes } == state.totalScannedBytes)
        #expect(usage.reduce(0) { $0 + $1.itemCount }
            == (state.scanReport?.items.count ?? -1))
        #expect(usage == usage.sorted {
            $0.bytes == $1.bytes
                ? $0.category.rawValue < $1.category.rawValue
                : $0.bytes > $1.bytes
        })
    }

    @Test("scanning the selected section does not scan the others")
    func scopedScanOnlySelectedRule() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        let system = home.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        try makeAgedCache(home, name: "app1")
        let logs = home.appendingPathComponent("Library/Logs/old.log")
        try FileManager.default.createDirectory(
            at: logs.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 1024).write(to: logs)

        let state = AppState(
            paths: .fixture(home: home), systemRoot: system,
            browserActivity: StubBrowserActivity())
        await state.load()
        await state.scan(scope: .rule("user-caches"))

        let caches = try #require(state.rule(for: "user-caches"))
        let logsRule = try #require(state.rule(for: "user-logs"))
        #expect(state.scanScope == .rule("user-caches"))
        #expect(state.scanSteps.count == 1)
        #expect(state.scanSteps.first?.state == .finished)
        #expect(state.scanSteps.first?.items == 1)
        #expect(state.scanOverallFraction == 1)
        #expect(state.scanCurrentRuleID == nil)
        #expect(state.scanStartedAt == nil)
        #expect(state.isRuleScanned(caches))
        #expect(!state.isRuleScanned(logsRule))
        #expect(state.items(for: logsRule).isEmpty)
        #expect(state.scanReport?.items.allSatisfy { $0.ruleID == "user-caches" } == true)
        #expect(state.selection == Set(state.items(for: caches).map(\.id)))
        #expect(state.phase == .results)
    }

    @Test("loads the built-in catalog and transitions to idle")
    func loadsCatalog() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

        let state = AppState(paths: .fixture(home: home))
        await state.load()

        #expect(state.phase == .idle)
        #expect(state.rules.count == 18)
        #expect(state.sidebarSelection == .overview)
        #expect(state.selectedRuleID == nil)
    }

    private func localizationBundle(_ code: String) throws -> Bundle {
        let path = try #require(L10n.bundle.path(forResource: code, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    private func pluralText(
        _ bundle: Bundle, _ key: String, _ count: Int, locale: String
    ) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: Locale(identifier: locale), count)
    }

    @Test("String Catalog: ru/en strings and pluralization")
    func localization() throws {
        let ru = try localizationBundle("ru")
        let en = try localizationBundle("en")

        #expect(ru.localizedString(forKey: "risk_safe", value: nil, table: nil) == "Безопасно")
        #expect(en.localizedString(forKey: "risk_safe", value: nil, table: nil) == "Safe")
        #expect(pluralText(ru, "items_count %lld", 1, locale: "ru_RU") == "1 элемент")
        #expect(pluralText(ru, "items_count %lld", 3, locale: "ru_RU") == "3 элемента")
        #expect(pluralText(ru, "items_count %lld", 5, locale: "ru_RU") == "5 элементов")
        #expect(pluralText(en, "items_count %lld", 2, locale: "en_US") == "2 items")
        #expect(pluralText(en, "files_count %lld", 1, locale: "en_US") == "1 file")
        #expect(pluralText(ru, "confirm_permanent_count %lld", 3, locale: "ru_RU")
            == "Безвозвратно: 3 элемента")
        let scanFormat = ru.localizedString(
            forKey: "scan_progress %@ %lld", value: nil, table: nil)
        #expect(String(format: scanFormat, locale: Locale(identifier: "ru_RU"), "Safari", 2)
            == "Safari: 2 элементов")
        #expect(ru.localizedString(
            forKey: "plan_error_browser %@", value: nil, table: nil)
            == "Закройте %@: историю нельзя удалять при запущенном браузере")
        #expect(ru.localizedString(forKey: "scan_all", value: nil, table: nil)
            == "Сканировать всё")
        #expect(ru.localizedString(
            forKey: "scan_scope_rule %@", value: nil, table: nil) == "Скан: «%@»")
    }

    @Test("permanent selection opens the confirmation sheet, not an error")
    func permanentSelectionOpensSheet() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }
        let system = home.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)

        let history = home.appendingPathComponent("Library/Safari/History.db")
        try FileManager.default.createDirectory(
            at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: history)

        let state = AppState(
            paths: .fixture(home: home), systemRoot: system,
            browserActivity: StubBrowserActivity())
        await state.load()
        await state.scan()

        let rule = try #require(state.rule(for: "safari-privacy"))
        let item = try #require(state.items(for: rule).first { $0.url.path == history.path })
        state.toggle(item)
        state.makePlan()

        #expect(state.phase == .results)
        #expect(state.showConfirm)
        #expect(state.hasPermanentSelection)

        // Without the checkbox, cleanup does not start and the file is left untouched.
        state.showConfirm = false
        await state.clean()
        if case .planFailed = state.phase {
            // expected
        } else {
            Issue.record("expected planFailed, got \(state.phase)")
        }
        #expect(FileManager.default.fileExists(atPath: history.path))
    }

    @Test("broken rule in the user catalog shows an error screen, not a crash")
    func catalogFailure() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

        let userRules = home.appendingPathComponent("Library/Application Support/Sweep/Rules", isDirectory: true)
        try FileManager.default.createDirectory(at: userRules, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: userRules.appendingPathComponent("broken.json"))

        let state = AppState(paths: .fixture(home: home))
        await state.load()

        if case .catalogFailed = state.phase {
            // expected
        } else {
            Issue.record("expected catalogFailed, got \(state.phase)")
        }
    }
}

@MainActor
@Suite("AppState stale scan")
struct AppStateStaleTests {
    @Test("stale report is kept, cache is deleted, dropItems does not recreate it")
    func staleLifecycle() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepStale-\(UUID().uuidString)/home", isDirectory: true)
        let system = base.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        let cache = base.appendingPathComponent("Library/Caches/app")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096)
            .write(to: cache.appendingPathComponent("cache.db"))
        let old = Date().addingTimeInterval(-3 * 86_400)
        for path in [cache.path, cache.appendingPathComponent("cache.db").path] {
            try FileManager.default.setAttributes(
                [.modificationDate: old], ofItemAtPath: path)
        }
        defer { try? FileManager.default.removeItem(at: base.deletingLastPathComponent()) }

        let home = PathUtils.canonical(base)
        let paths = AppPaths.fixture(home: home)
        let state = AppState(paths: paths, systemRoot: system)
        await state.load()
        await state.scan(scope: .all)
        let report = try #require(state.scanReport)
        let cacheFile = home.appendingPathComponent(
            "Library/Application Support/Sweep/Scan/scan.json")
        #expect(FileManager.default.fileExists(atPath: cacheFile.path))

        state.markScanStale()
        #expect(state.scanStale)
        #expect(state.scanReport?.items.map(\.id) == report.items.map(\.id))
        #expect(!FileManager.default.fileExists(atPath: cacheFile.path))

        let firstPath = try #require(report.items.first?.url.path)
        state.dropItems(paths: [firstPath])
        #expect(state.scanStale)
        #expect(state.scanReport?.items.contains { $0.url.path == firstPath } == false)
        #expect(!FileManager.default.fileExists(atPath: cacheFile.path))

        await state.scan(scope: .all)
        #expect(!state.scanStale)
        #expect(FileManager.default.fileExists(atPath: cacheFile.path))
    }

    @Test("partial scan does not clear stale")
    func partialScanKeepsStale() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepStalePartial-\(UUID().uuidString)/home", isDirectory: true)
        let system = base.deletingLastPathComponent()
            .appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        let cache = base.appendingPathComponent("Library/Caches/app")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096)
            .write(to: cache.appendingPathComponent("cache.db"))
        defer { try? FileManager.default.removeItem(at: base.deletingLastPathComponent()) }

        let home = PathUtils.canonical(base)
        let state = AppState(paths: .fixture(home: home), systemRoot: system)
        await state.load()
        await state.scan(scope: .all)
        state.markScanStale()
        await state.scan(scope: .rule("user-caches"))
        #expect(state.scanStale)
        let cacheFile = home.appendingPathComponent(
            "Library/Application Support/Sweep/Scan/scan.json")
        #expect(!FileManager.default.fileExists(atPath: cacheFile.path))
    }
}
