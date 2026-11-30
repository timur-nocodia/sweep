import Foundation
import Observation
import SweepCore

/// Top-level sidebar item: an overview of all sections or a specific rule.
public enum SidebarItem: Hashable, Sendable {
    case overview
    case disk
    case rule(String)
}

/// How much space a category takes up in scan results and how much of it is selected.
public struct CategoryUsage: Identifiable, Equatable, Sendable {
    public let category: SweepCore.Category
    public let bytes: Int64
    public let itemCount: Int
    public let selectedCount: Int

    public var id: SweepCore.Category { category }

    public init(
        category: SweepCore.Category,
        bytes: Int64,
        itemCount: Int,
        selectedCount: Int
    ) {
        self.category = category
        self.bytes = bytes
        self.itemCount = itemCount
        self.selectedCount = selectedCount
    }
}

@MainActor
@Observable
public final class AppState {
    public enum Phase: Equatable {
        case loading
        case catalogFailed(String)
        case idle
        case scanning
        case results
        case planFailed(String)
        case cleaning
        case report
        case undoing
        case undoReport
    }

    public private(set) var phase: Phase = .loading
    public private(set) var rules: [Rule] = []
    public private(set) var scanReport: ScanReport?
    public private(set) var cleanReports: [CleanReport] = []
    public private(set) var undoReport: UndoReport?
    public private(set) var progressText = ""
    public private(set) var progressFraction: Double?
    public private(set) var selection: Set<String> = []

    // Live scan model: what is being scanned and how each section is progressing.
    public private(set) var scanScope: ScanScope = .all
    public private(set) var scanSteps: [ScanStep] = []
    public private(set) var scannedRuleIDs: Set<String> = []
    public private(set) var scanStartedAt: Date?
    public private(set) var scanCurrentRuleID: String?
    /// The report is kept for context but may be incomplete after undo.
    public private(set) var scanStale = false

    public var sidebarSelection: SidebarItem? = .overview
    public var showConfirm = false
    public var allowPermanent = false

    private let paths: AppPaths
    private let systemRoot: URL
    private let browserActivity: any BrowserActivityChecking
    private var policy: PathPolicy?
    private var journal: Journal?
    private var scanCancellation: CancellationFlag?
    private var cleanCancellation: CancellationFlag?
    private var cacheWriteTask: Task<Void, Never>?

    public init(
        paths: AppPaths = .live(),
        systemRoot: URL = URL(fileURLWithPath: "/", isDirectory: true),
        browserActivity: any BrowserActivityChecking = SystemBrowserActivity()
    ) {
        self.paths = paths
        self.systemRoot = systemRoot
        self.browserActivity = browserActivity
    }

    // MARK: - Derived state

    public var isBusy: Bool {
        switch phase {
        case .loading, .scanning, .cleaning, .undoing: return true
        default: return false
        }
    }

    public var canClean: Bool {
        phase == .results && !selection.isEmpty
    }

    public var hasTCCWarnings: Bool {
        scanReport?.warnings.contains { $0.code == .blockedByTCC } ?? false
    }

    public var scanOverallFraction: Double {
        guard !scanSteps.isEmpty else { return 0 }
        let finished = scanSteps.filter { $0.state == .finished }.count
        // Half a step for the current section: the screen should show movement,
        // but the "N of M" counter stays an honest count of finished sections.
        let current = scanSteps.contains { $0.state == .scanning } ? 0.5 : 0
        return min(1, (Double(finished) + current) / Double(scanSteps.count))
    }

    public var scanFinishedRules: Int {
        scanSteps.filter { $0.state == .finished }.count
    }

    public var scanCurrentStep: ScanStep? {
        scanCurrentRuleID.flatMap { id in scanSteps.first { $0.id == id } }
    }

    public var scanTotalBytes: Int64 {
        scanSteps.reduce(0) { $0 + $1.bytes }
    }

    public var scanScopeTitle: String {
        switch scanScope {
        case .all:
            return L10n.scanScopeAll
        case .rule(let id):
            return L10n.scanScopeRule(rule(for: id).map(L10n.ruleTitle) ?? id)
        case .category(let category):
            return L10n.scanScopeCategory(L10n.category(category))
        }
    }

    public func isRuleScanned(_ rule: Rule) -> Bool {
        scannedRuleIDs.contains(rule.id)
    }

    // MARK: - Loading

    public func load() async {
        do {
            let policy = try PathPolicy.standard(
                home: paths.home, support: paths.support, systemRoot: systemRoot)
            guard let bundled = SweepResources.rulesV1 else {
                throw RuleCatalogError.unreadable(paths.support, "no bundled catalog")
            }
            let rules = try RuleCatalog.load(
                bundled: bundled, user: paths.userRules, home: paths.home, allow: policy.allow)
            journal = try Journal(url: paths.journal)
            self.policy = policy
            self.rules = rules
            sidebarSelection = .overview
            loadCachedScan()
            // If a previous scan exists, it should be immediately available for cleanup:
            // the results phase, not idle.
            phase = scanReport == nil ? .idle : .results
        } catch {
            phase = .catalogFailed(String(describing: error))
        }
    }

    // MARK: - Scan

    public func scan(scope: ScanScope = .all) async {
        guard !isBusy else { return }
        guard let policy else { return }
        let scoped = scopedRules(for: scope)
        guard !scoped.isEmpty else { phase = .idle; return }

        let cancellation = CancellationFlag()
        let previousScope = scanScope
        scanCancellation = cancellation
        scanScope = scope
        scanStartedAt = Date()
        scanCurrentRuleID = scoped.first?.id
        scanSteps = scoped.map {
            ScanStep(id: $0.id, title: L10n.ruleTitle($0))
        }
        if !scanSteps.isEmpty {
            scanSteps[0].state = .scanning
        }
        // Leave the old report untouched until finished: if the scan is cancelled,
        // the results and selection stay as they were. The scan screen covers everything anyway.
        phase = .scanning
        progressText = L10n.scanning
        progressFraction = nil
        let engine = ScanEngine(policy: policy)

        do {
            for try await event in engine.scan(rules: scoped) {
                if cancellation.isCancelled { break }
                switch event {
                case .progress(let progress):
                    applyScanProgress(progress)
                case .finished(let report):
                    guard !cancellation.isCancelled else { break }
                    scanReport = report
                    selection = Set(
                        report.items
                            .filter { rule(for: $0.ruleID)?.risk == .safe }
                            .map(\.id))
                    scannedRuleIDs = Set(scoped.map(\.id))
                    if scope == .all, report.state == .complete {
                        scanStale = false
                    }
                    // Full and category scans are shown at the top; scanning
                    // a single section keeps the user in that section.
                    if case .rule = scope {} else { sidebarSelection = .overview }
                    finishScanSteps()
                    phase = .results
                    progressText = ""
                    persistScanCache()
                }
            }
            if cancellation.isCancelled {
                scanScope = previousScope
                resetScanProgress(cancelled: true)
            } else if phase == .scanning {
                scanScope = previousScope
                resetScanProgress(cancelled: false)
            }
        } catch {
            scanScope = previousScope
            resetScanProgress(cancelled: cancellation.isCancelled, error: error)
        }
        scanCancellation = nil
    }

    private func scopedRules(for scope: ScanScope) -> [Rule] {
        switch scope {
        case .all:
            return rules
        case .rule(let id):
            return rules.filter { $0.id == id }
        case .category(let category):
            return rules.filter { $0.category == category }
        }
    }

    private func applyScanProgress(_ progress: ScanProgress) {
        guard let index = scanSteps.firstIndex(where: { $0.id == progress.ruleID }) else {
            return
        }
        for i in scanSteps.indices where i < index && scanSteps[i].state != .finished {
            scanSteps[i].state = .finished
            scanSteps[i].currentPath = nil
        }
        scanSteps[index].items = progress.processedItems
        scanSteps[index].bytes = progress.bytes
        scanSteps[index].currentPath = progress.currentPath
        // The rule's final event arrives with currentPath == nil.
        if progress.currentPath == nil {
            scanSteps[index].state = .finished
            scanCurrentRuleID = nil
        } else {
            scanSteps[index].state = .scanning
            scanCurrentRuleID = progress.ruleID
        }
        progressText = L10n.scanProgress(
            rule: scanSteps[index].title, items: progress.processedItems)
    }

    private func finishScanSteps() {
        for index in scanSteps.indices {
            scanSteps[index].state = .finished
            scanSteps[index].currentPath = nil
        }
        scanCurrentRuleID = nil
        scanStartedAt = nil
    }

    private func resetScanProgress(cancelled: Bool, error: Error? = nil) {
        // The old report is not cleared at scan start: after cancel/error
        // we return to it rather than to an empty idle.
        phase = scanReport == nil ? .idle : .results
        if cancelled {
            progressText = L10n.statusCancelled
        } else if let error {
            progressText = L10n.scanFailed(String(describing: error))
        } else {
            progressText = ""
        }
        scanSteps = []
        scanCurrentRuleID = nil
        scanStartedAt = nil
    }

    public func cancelScan() {
        // Do not change the phase: the scan ends at the next flag check,
        // otherwise a second scan could start on top of the still-running first.
        scanCancellation?.cancel()
        progressText = L10n.statusCancelled
    }

    // MARK: - Cleanup

    public func makePlan() {
        guard sidebarSelection != .disk else { return }
        do {
            // Plan validation only: the irreversibility confirmation is shown in the sheet.
            _ = try buildPlans()
            showConfirm = true
        } catch {
            phase = .planFailed(message(for: error))
        }
    }

    public func clean() async {
        guard !isBusy else { return }
        guard let policy, let journal else { return }
        let plans: [CleanPlan]
        do {
            plans = try buildPlans()
        } catch {
            phase = .planFailed(message(for: error))
            return
        }
        if plans.contains(where: { $0.mode == .permanent }) && !allowPermanent {
            phase = .planFailed(L10n.planErrorConfirmation)
            return
        }

        let cancellation = CancellationFlag()
        cleanCancellation = cancellation
        let cleaner = Cleaner(
            policy: policy, journal: journal, trashing: SystemTrash(),
            clock: { Date() }, browserActivity: browserActivity,
            isCancelled: { cancellation.isCancelled })
        phase = .cleaning
        progressFraction = 0
        var reports: [CleanReport] = []

        for plan in plans {
            progressText = L10n.cleaning
            let report = await cleaner.clean(plan, runID: UUID()) { progress in
                let fraction = progress.total > 0
                    ? Double(progress.processed) / Double(progress.total)
                    : 0
                Task { @MainActor in
                    progressFraction = fraction
                    progressText = L10n.cleanProgress(
                        processed: progress.processed, total: progress.total)
                }
            }
            reports.append(report)
            if report.cancelled { break }
        }

        cleanReports = reports
        removeSucceededItems(from: reports)
        progressText = ""
        progressFraction = nil
        allowPermanent = false
        phase = .report
        cleanCancellation = nil
    }

    public func cancelClean() {
        cleanCancellation?.cancel()
    }

    public func undo(runID: UUID) async {
        guard let journal else { return }
        phase = .undoing
        let report = await UndoService(journal: journal).undo(runID: runID)
        undoReport = report
        restoreItems(from: report)
        phase = .undoReport
    }

    public func showResults() {
        phase = scanReport == nil ? .idle : .results
    }

    public func showReport() {
        phase = cleanReports.isEmpty ? .idle : .report
    }

    // MARK: - Selection

    public func toggle(_ item: ScanItem) {
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
        scheduleCacheWrite()
    }

    public func isSelected(_ item: ScanItem) -> Bool { selection.contains(item.id) }

    /// Whether the path policy allows deleting the item (root leftovers are view-only).
    public func canDelete(_ item: ScanItem) -> Bool {
        guard let policy, let rule = rule(for: item.ruleID) else { return false }
        let mode: PathPolicy.Mode = (rule.kind == .largeFiles || rule.kind == .spaceCleanup)
            ? .explicitlyApproved : .deletable
        return policy.verdict(
            for: item.url, rule: rule, newestMTime: item.newestMTime,
            now: Date(), mode: mode) == .allowed
    }

    public func items(for rule: Rule) -> [ScanItem] {
        scanReport?.items(ruleID: rule.id) ?? []
    }

    public func selectedItems(for rule: Rule) -> [ScanItem] {
        items(for: rule).filter { selection.contains($0.id) }
    }

    public func totalBytes(for rule: Rule) -> Int64 {
        items(for: rule).reduce(0) { $0 + $1.allocatedBytes }
    }

    public var selectedBytes: Int64 {
        guard let scanReport else { return 0 }
        return scanReport.items.filter { selection.contains($0.id) }
            .reduce(0) { $0 + $1.allocatedBytes }
    }

    public func selectedCount(mode: DeletionMode) -> Int {
        rules.filter { $0.deletion == mode }
            .reduce(0) { $0 + selectedItems(for: $1).count }
    }

    public var hasPermanentSelection: Bool {
        selectedCount(mode: .permanent) > 0
    }

    public func rule(for id: String) -> Rule? {
        rules.first { $0.id == id }
    }

    /// Compatibility accessor: nil when "Overview" is selected.
    public var selectedRuleID: String? {
        get {
            if case .rule(let id) = sidebarSelection { return id }
            return nil
        }
        set {
            sidebarSelection = newValue.map(SidebarItem.rule)
        }
    }

    public var selectedRule: Rule? {
        guard case .rule(let id) = sidebarSelection else { return nil }
        return rule(for: id)
    }

    public var selectedSectionCount: Int {
        rules.filter { !selectedItems(for: $0).isEmpty }.count
    }

    public var totalScannedBytes: Int64 {
        scanReport?.items.reduce(0) { $0 + $1.allocatedBytes } ?? 0
    }

    /// Breakdown of findings by category — for the colored "what takes up space" bar.
    public var categoryUsage: [CategoryUsage] {
        guard let scanReport else { return [] }
        var totals: [SweepCore.Category: (bytes: Int64, items: Int, selected: Int)] = [:]
        for item in scanReport.items {
            guard let rule = rule(for: item.ruleID) else { continue }
            var value = totals[rule.category] ?? (0, 0, 0)
            value.bytes += item.allocatedBytes
            value.items += 1
            if selection.contains(item.id) {
                value.selected += 1
            }
            totals[rule.category] = value
        }
        return totals.map { category, value in
            CategoryUsage(
                category: category,
                bytes: value.bytes,
                itemCount: value.items,
                selectedCount: value.selected)
        }
        .filter { $0.itemCount > 0 }
        .sorted {
            if $0.bytes == $1.bytes {
                return $0.category.rawValue < $1.category.rawValue
            }
            return $0.bytes > $1.bytes
        }
    }

    public func selectedBytes(mode: DeletionMode) -> Int64 {
        rules.filter { $0.deletion == mode }.reduce(0) { total, rule in
            total + selectedItems(for: rule).reduce(0) { $0 + $1.allocatedBytes }
        }
    }

    /// Select everything safe found in the scanned sections.
    public func selectSafeItems() {
        guard let scanReport else { return }
        selection.formUnion(
            scanReport.items
                .filter { rule(for: $0.ruleID)?.risk == .safe }
                .map(\.id))
        scheduleCacheWrite()
    }

    public func clearSelection() {
        selection.removeAll()
        scheduleCacheWrite()
    }

    public var hasAllSafeSelected: Bool {
        guard let scanReport else { return false }
        let safe = Set(
            scanReport.items
                .filter { rule(for: $0.ruleID)?.risk == .safe }
                .map(\.id))
        return !safe.isEmpty && safe.isSubset(of: selection)
    }

    // MARK: - Last scan cache

    public var spaceCleanupDependencies: SpaceCleanupDependencies? {
        guard let policy, let journal else { return nil }
        return SpaceCleanupDependencies(
            policy: policy,
            journal: journal,
            trashing: SystemTrash(),
            clock: { Date() })
    }

    /// After undo the report stays for context but is marked stale; the cache
    /// is deleted so incomplete data is not loaded after a restart.
    public func markScanStale() {
        guard scanReport != nil else { return }
        scanStale = true
        cacheWriteTask?.cancel()
        cacheWriteTask = nil
        try? FileManager.default.removeItem(at: paths.scanCache)
    }

    /// Removes successfully deleted paths (and their descendants) from the report and cache.
    public func dropItems(paths: Set<String>) {
        guard let report = scanReport, !paths.isEmpty else { return }
        let roots = paths.map { PathUtils.normalize($0) }
        let kept = report.items.filter { item in
            let path = PathUtils.normalize(item.url.path)
            return !roots.contains(where: { PathUtils.isInside(path, $0) })
        }
        guard kept.count != report.items.count else { return }
        let keptIDs = Set(kept.map(\.id))
        scanReport = ScanReport(
            startedAt: report.startedAt,
            duration: report.duration,
            items: kept,
            warnings: report.warnings,
            state: report.state)
        selection = selection.intersection(keptIDs)
        if scanStale {
            try? FileManager.default.removeItem(at: self.paths.scanCache)
        } else {
            persistScanCache()
        }
    }

    private func loadCachedScan() {
        guard let cache = ScanCache.load(from: paths.scanCache) else { return }
        let known = Set(rules.map(\.id))
        let items = cache.items
            .filter { known.contains($0.ruleID) }
            .map(\.scanItem)
            .sorted { ($0.ruleID, $0.url.path) < ($1.ruleID, $1.url.path) }
        let warnings = cache.warnings.filter { known.contains($0.ruleID) }

        scanReport = ScanReport(
            startedAt: cache.scannedAt,
            duration: cache.duration,
            items: items,
            warnings: warnings,
            state: .complete)
        scannedRuleIDs = Set(cache.scannedRuleIDs).intersection(known)
        selection = Set(cache.selection).intersection(Set(items.map(\.id)))
        if case .rule(let id) = cache.scope, !known.contains(id) {
            scanScope = .all
        } else {
            scanScope = cache.scope
        }
    }

    private func persistScanCache() {
        guard !scanStale else {
            try? FileManager.default.removeItem(at: paths.scanCache)
            return
        }
        guard let scanReport else { return }
        let cache = ScanCache.make(
            report: scanReport,
            scope: scanScope,
            scannedRuleIDs: scannedRuleIDs,
            selection: selection)
        ScanCache.save(cache, to: paths.scanCache)
    }

    private func scheduleCacheWrite() {
        cacheWriteTask?.cancel()
        cacheWriteTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            persistScanCache()
        }
    }

    private func removeSucceededItems(from reports: [CleanReport]) {
        let cleaned = reports.flatMap(\.succeeded)
        guard !cleaned.isEmpty else { return }
        let ids = Set(cleaned.map(\.id))
        if let report = scanReport {
            scanReport = ScanReport(
                startedAt: report.startedAt,
                duration: report.duration,
                items: report.items.filter { !ids.contains($0.id) },
                warnings: report.warnings,
                state: report.state)
        }
        selection.subtract(ids)
        persistScanCache()
    }

    private func restoreItems(from undo: UndoReport) {
        guard !undo.restored.isEmpty, let report = scanReport else { return }
        let restoredPaths = Set(undo.restored.map(\.path))
        var items = report.items
        var known = Set(items.map(\.id))
        for clean in cleanReports {
            for item in clean.succeeded
            where restoredPaths.contains(item.url.path) && !known.contains(item.id) {
                items.append(item)
                known.insert(item.id)
            }
        }
        guard items.count != report.items.count else { return }
        items.sort { ($0.ruleID, $0.url.path) < ($1.ruleID, $1.url.path) }
        scanReport = ScanReport(
            startedAt: report.startedAt,
            duration: report.duration,
            items: items,
            warnings: report.warnings,
            state: report.state)
        persistScanCache()
    }

    // MARK: - Internals

    private func buildPlans() throws -> [CleanPlan] {
        guard let policy else { throw PlanError.emptySelection }
        let planner = CleanPlanner(browserActivity: browserActivity)
        var plans: [CleanPlan] = []
        var sawSelection = false

        for rule in rules {
            let items = selectedItems(for: rule)
            guard !items.isEmpty else { continue }
            sawSelection = true
            do {
                plans.append(try planner.plan(
                    items: items, rule: rule, policy: policy, now: Date(),
                    allowLargeFiles: true))
            } catch PlanError.policyDeniedAll {
                continue
            }
        }

        guard !plans.isEmpty else {
            throw sawSelection ? PlanError.policyDeniedAll : PlanError.emptySelection
        }
        return plans
    }

    private func message(for error: Error) -> String {
        switch error {
        case PlanError.emptySelection: return L10n.planErrorEmpty
        case PlanError.policyDeniedAll: return L10n.planErrorPolicy
        case PlanError.mixedModes: return L10n.planErrorMixed
        case PlanError.invalidSelection: return L10n.planErrorInvalid
        case PlanError.browserRunning(let browsers): return L10n.planErrorBrowser(browsers)
        default: return L10n.planErrorUnknown(String(describing: error))
        }
    }
}

/// Cooperative cancellation not tied to a Task: the Cancel button and Cleaner
/// live in different contexts, and the flag survives actor switches.
private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}
