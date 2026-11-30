import Foundation

public struct CleanPlanner: Sendable {
    private let browserActivity: any BrowserActivityChecking

    public init(browserActivity: any BrowserActivityChecking = SystemBrowserActivity()) {
        self.browserActivity = browserActivity
    }

    /// A plan for a single rule: mixing rules and modes is impossible by construction.
    public func plan(
        items: [ScanItem],
        rule: Rule,
        policy: PathPolicy,
        now: Date,
        allowLargeFiles: Bool = false
    ) throws -> CleanPlan {
        guard !items.isEmpty else { throw PlanError.emptySelection }
        guard items.allSatisfy({ $0.ruleID == rule.id }) else { throw PlanError.mixedModes }
        if rule.kind == .largeFiles && !allowLargeFiles { throw PlanError.policyDeniedAll }
        if rule.kind == .bundle {
            // A bundle rule item is either an `.app` leaf or a bundle-id leftover.
            for item in items {
                guard item.isApplicationBundle || item.bundleIdentifier != nil else {
                    throw PlanError.invalidSelection
                }
            }
        }
        if rule.kind == .privacy {
            let browsers = rule.browsers ?? []
            if browserActivity.isRunning(bundleIdentifiers: browsers) {
                throw PlanError.browserRunning(
                    BrowserCatalog.displayNames(for: browsers))
            }
        }

        var actions: [PlannedAction] = []
        var rejected: [CleanFailure] = []

        let mode: PathPolicy.Mode = (rule.kind == .largeFiles || rule.kind == .spaceCleanup)
            ? .explicitlyApproved : .deletable
        for item in items.sorted(by: { $0.url.path < $1.url.path }) {
            switch policy.verdict(
                for: item.url, rule: rule, newestMTime: item.newestMTime,
                now: now, mode: mode) {
            case .allowed:
                actions.append(PlannedAction(item: item, identity: item.identity))
            case .denied(let reason):
                rejected.append(CleanFailure(
                    path: item.url.path, reason: .deniedByPolicy, detail: reason.rawValue))
            }
        }

        guard !actions.isEmpty else { throw PlanError.policyDeniedAll }
        return CleanPlan(rule: rule, mode: rule.deletion, actions: actions, rejected: rejected)
    }
}
