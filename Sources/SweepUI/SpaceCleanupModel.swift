import Foundation
import Observation
import SweepCore

/// Dependencies for manual cleanup. Assembled by AppState so it can use the
/// shared Journal and the same PathPolicy as the rest of the app.
public struct SpaceCleanupDependencies: Sendable {
    public let policy: PathPolicy
    public let journal: Journal
    public let trashing: any Trashing
    public let clock: @Sendable () -> Date

    public init(
        policy: PathPolicy,
        journal: Journal,
        trashing: any Trashing,
        clock: @escaping @Sendable () -> Date
    ) {
        self.policy = policy
        self.journal = journal
        self.trashing = trashing
        self.clock = clock
    }
}

@MainActor
@Observable
final class SpaceCleanupModel {
    enum State: Equatable {
        case idle
        case confirming
        case cleaning
        case done
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var title = ""
    private(set) var items: [SpaceCleanItem] = []
    private(set) var denied: [(path: String, reason: SpaceDenialReason)] = []
    private(set) var report: CleanReport?
    private(set) var undoReport: UndoReport?

    var onCleaned: (@MainActor (Set<String>) -> Void)?
    var onRestored: (@MainActor () -> Void)?

    private let dependencies: SpaceCleanupDependencies
    private let guardrail: SpaceDeletionGuard
    private var plan: CleanPlan?

    init(dependencies: SpaceCleanupDependencies) {
        self.dependencies = dependencies
        self.guardrail = SpaceDeletionGuard(
            home: dependencies.policy.home,
            deny: dependencies.policy.deny,
            protectedPaths: dependencies.policy.protectedPaths,
            trashRoot: dependencies.policy.trashRoot)
    }

    var selectedBytes: Int64 {
        items.reduce(0) { $0 + $1.allocatedBytes }
    }

    func prepare(items: [SpaceCleanItem], title: String) {
        report = nil
        undoReport = nil
        denied = []
        plan = nil
        self.title = title

        guard !items.isEmpty else {
            self.items = []
            state = .failed("emptySelection")
            return
        }

        // Preflight rule with all candidates: PathPolicy checks the exact root
        // of each item, not only the already-allowed ones.
        let preflight = Rule(
            id: "space-clean-preflight",
            title: "Space cleanup",
            category: .files,
            risk: .caution,
            kind: .spaceCleanup,
            roots: items.map(\.url.path),
            deletion: .trash)
        let now = dependencies.clock()

        var allowed: [SpaceCleanItem] = []
        var deniedItems: [(String, SpaceDenialReason)] = []
        for item in items {
            if let reason = guardrail.check(item.url, context: item.context) {
                deniedItems.append((item.url.path, reason))
                continue
            }
            let verdict = dependencies.policy.verdict(
                for: item.url,
                rule: preflight,
                newestMTime: item.newestMTime,
                now: now,
                mode: .explicitlyApproved)
            switch verdict {
            case .allowed:
                allowed.append(item)
            case .denied:
                deniedItems.append((item.url.path, .policyDenied))
            }
        }

        self.items = allowed
        self.denied = deniedItems
        guard !allowed.isEmpty else {
            state = .failed("policyDeniedAll")
            return
        }

        let rule = Rule(
            id: "space-clean",
            title: "Space cleanup",
            category: .files,
            risk: .caution,
            kind: .spaceCleanup,
            roots: allowed.map(\.url.path),
            deletion: .trash)
        do {
            plan = try CleanPlanner().plan(
                items: allowed.map { $0.scanItem(ruleID: rule.id) },
                rule: rule,
                policy: dependencies.policy,
                now: now,
                allowLargeFiles: true)
            state = .confirming
        } catch {
            state = .failed(String(describing: error))
        }
    }

    func cancel() {
        state = .idle
        plan = nil
        items = []
        denied = []
    }

    func clean() async {
        guard state == .confirming, let plan else { return }
        state = .cleaning
        let runID = UUID()
        let cleaner = Cleaner(
            policy: dependencies.policy,
            journal: dependencies.journal,
            trashing: dependencies.trashing,
            clock: dependencies.clock)
        let result = await cleaner.clean(plan, runID: runID) { _ in }
        report = result
        state = .done
        let succeeded = Set(result.succeeded.map(\.url.path))
        if !succeeded.isEmpty {
            onCleaned?(succeeded)
        }
    }

    func undo() async {
        guard let report else { return }
        let result = await UndoService(journal: dependencies.journal)
            .undo(runID: report.runID)
        undoReport = result
        if !result.restored.isEmpty {
            onRestored?()
        }
    }

    func dismiss() {
        state = .idle
        plan = nil
        items = []
        denied = []
        report = nil
        undoReport = nil
    }
}
