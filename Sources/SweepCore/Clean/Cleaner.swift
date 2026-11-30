import Foundation

public struct Cleaner: Cleaning {
    private let policy: PathPolicy
    private let journal: any Journaling
    private let trashing: any Trashing
    private let clock: Clock
    private let browserActivity: any BrowserActivityChecking
    private let isCancelled: @Sendable () -> Bool
    private let calculator = SizeCalculator()

    public init(
        policy: PathPolicy,
        journal: any Journaling,
        trashing: any Trashing,
        clock: @escaping Clock,
        browserActivity: any BrowserActivityChecking = SystemBrowserActivity(),
        isCancelled: @escaping @Sendable () -> Bool = { Task.isCancelled }
    ) {
        self.policy = policy
        self.journal = journal
        self.trashing = trashing
        self.clock = clock
        self.browserActivity = browserActivity
        self.isCancelled = isCancelled
    }

    public func clean(
        _ plan: CleanPlan,
        runID: UUID,
        progress: @Sendable (CleanProgress) -> Void
    ) async -> CleanReport {
        let startedAt = clock()

        // Re-check before journaling: the browser may have been opened after the plan was built.
        if plan.rule.kind == .privacy,
           browserActivity.isRunning(bundleIdentifiers: plan.rule.browsers ?? []) {
            return CleanReport(
                runID: runID, ruleID: plan.rule.id, mode: plan.mode,
                startedAt: startedAt, finishedAt: clock(),
                trashedBytes: 0, deletedBytes: 0,
                succeeded: [], failures: [], cancelled: false,
                abortedReason: "browserRunning", journalDegraded: false)
        }

        let entries = plan.actions.enumerated().map { index, action in
            JournalEntry(
                runID: runID, seq: index + 1, ruleID: plan.rule.id, mode: plan.mode,
                sourcePath: action.item.url.path, trashPath: nil,
                identity: action.identity, allocatedBytes: action.item.allocatedBytes,
                state: .pending, createdAt: startedAt)
        }

        do {
            try journal.begin(runID: runID, entries: entries)
        } catch {
            return CleanReport(
                runID: runID, ruleID: plan.rule.id, mode: plan.mode,
                startedAt: startedAt, finishedAt: clock(),
                trashedBytes: 0, deletedBytes: 0,
                succeeded: [], failures: [], cancelled: false,
                abortedReason: "journal", journalDegraded: false)
        }

        var succeeded: [ScanItem] = []
        var failures: [CleanFailure] = []
        var trashedBytes: Int64 = 0
        var deletedBytes: Int64 = 0
        var cancelled = false
        var degraded = false

        func settle(_ seq: Int, _ state: EntryState, _ trashPath: URL?) {
            do {
                try journal.settle(runID: runID, seq: seq, state: state, trashPath: trashPath)
            } catch {
                degraded = true
            }
        }

        for (index, action) in plan.actions.enumerated() {
            if isCancelled() {
                cancelled = true
                for rest in entries[index...] {
                    settle(rest.seq, .aborted, nil)
                }
                break
            }

            let item = action.item
            progress(CleanProgress(
                runID: runID, ruleID: plan.rule.id,
                processed: index, total: plan.actions.count, currentPath: item.url.path))

            if plan.rule.kind == .bundle,
               !item.isApplicationBundle, item.bundleIdentifier == nil {
                failures.append(CleanFailure(
                    path: item.url.path, reason: .deniedByPolicy, detail: "invalidSelection"))
                settle(index + 1, .failed, nil)
                continue
            }

            guard let current = policy.identity(of: item.url), current == action.identity else {
                failures.append(CleanFailure(path: item.url.path, reason: .identityChanged))
                settle(index + 1, .failed, nil)
                continue
            }

            var newestMTime = item.newestMTime
            // Bundle does not check freshness (unlike trash): leftovers change often,
            // and the protection is the explicit app selection plus identity verification.
            if plan.rule.kind != .trash, plan.rule.kind != .bundle {
                let registry = InodeRegistry()
                guard let measurement = calculator.measure(item.url, registry: registry) else {
                    failures.append(CleanFailure(path: item.url.path, reason: .notFound))
                    settle(index + 1, .failed, nil)
                    continue
                }
                newestMTime = measurement.newestMTime
            }

            if let failure = evaluate(item: item, rule: plan.rule, newestMTime: newestMTime) {
                failures.append(failure)
                settle(index + 1, .failed, nil)
                continue
            }

            do {
                switch plan.mode {
                case .trash:
                    let trashURL = try trashing.trash(item.url)
                    trashedBytes += item.allocatedBytes
                    succeeded.append(item)
                    settle(index + 1, .completed, trashURL)
                case .permanent:
                    try FileManager.default.removeItem(at: item.url)
                    deletedBytes += item.allocatedBytes
                    succeeded.append(item)
                    settle(index + 1, .completed, nil)
                }
            } catch {
                let stillExists = FileManager.default.fileExists(atPath: item.url.path)
                let reason: FailureReason = plan.mode == .trash ? .trashFailed : .deleteFailed
                failures.append(CleanFailure(path: item.url.path, reason: reason))
                settle(index + 1, stillExists ? (plan.mode == .permanent ? .partiallyDeleted : .failed) : .completed, nil)
            }
        }

        progress(CleanProgress(
            runID: runID, ruleID: plan.rule.id,
            processed: plan.actions.count, total: plan.actions.count, currentPath: ""))

        return CleanReport(
            runID: runID, ruleID: plan.rule.id, mode: plan.mode,
            startedAt: startedAt, finishedAt: clock(),
            trashedBytes: trashedBytes, deletedBytes: deletedBytes,
            succeeded: succeeded, failures: failures,
            cancelled: cancelled, abortedReason: nil, journalDegraded: degraded)
    }

    private func evaluate(item: ScanItem, rule: Rule, newestMTime: Date) -> CleanFailure? {
        let mode: PathPolicy.Mode = (rule.kind == .largeFiles || rule.kind == .spaceCleanup)
            ? .explicitlyApproved : .deletable
        switch policy.verdict(
            for: item.url, rule: rule, newestMTime: newestMTime,
            now: clock(), mode: mode) {
        case .allowed:
            return nil
        case .denied(.tooRecent):
            return CleanFailure(path: item.url.path, reason: .tooRecent)
        case .denied(let reason):
            return CleanFailure(path: item.url.path, reason: .deniedByPolicy, detail: reason.rawValue)
        }
    }
}
