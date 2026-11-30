import Foundation

public struct PlannedAction: Sendable, Equatable {
    public let item: ScanItem
    public let identity: ItemIdentity

    public init(item: ScanItem, identity: ItemIdentity) {
        self.item = item
        self.identity = identity
    }
}

public struct CleanPlan: Sendable {
    public let rule: Rule
    public let mode: DeletionMode
    public let actions: [PlannedAction]
    public let rejected: [CleanFailure]

    public init(rule: Rule, mode: DeletionMode, actions: [PlannedAction], rejected: [CleanFailure]) {
        self.rule = rule
        self.mode = mode
        self.actions = actions
        self.rejected = rejected
    }
}

public enum PlanError: Error, Equatable, Sendable {
    case emptySelection
    case mixedModes
    case policyDeniedAll
    /// `kind: bundle`: the item is neither an `.app` nor a bundle-id leftover.
    case invalidSelection
    /// `kind: privacy`: a browser is running, deleting history is forbidden.
    case browserRunning(String)
}

extension PlanError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .emptySelection:
            return "nothing selected"
        case .mixedModes:
            return "rules or deletion modes are mixed"
        case .policyDeniedAll:
            return "policy denied all items"
        case .invalidSelection:
            return "selection contains an item that does not belong to the rule"
        case .browserRunning(let browsers):
            return "close the browser: \(browsers)"
        }
    }
}

public enum FailureReason: String, Codable, Sendable {
    case permissionDenied
    case notFound
    case identityChanged
    case deniedByPolicy
    case tooRecent
    case trashFailed
    case deleteFailed
    case readOnlyVolume
}

public struct CleanFailure: Sendable, Codable, Equatable {
    public let path: String
    public let reason: FailureReason
    public let detail: String?

    public init(path: String, reason: FailureReason, detail: String? = nil) {
        self.path = path
        self.reason = reason
        self.detail = detail
    }
}

public struct CleanProgress: Sendable, Equatable {
    public let runID: UUID
    public let ruleID: String
    public let processed: Int
    public let total: Int
    public let currentPath: String

    public init(runID: UUID, ruleID: String, processed: Int, total: Int, currentPath: String) {
        self.runID = runID
        self.ruleID = ruleID
        self.processed = processed
        self.total = total
        self.currentPath = currentPath
    }
}

public struct CleanReport: Sendable {
    public let runID: UUID
    public let ruleID: String
    public let mode: DeletionMode
    public let startedAt: Date
    public let finishedAt: Date
    public let trashedBytes: Int64
    public let deletedBytes: Int64
    public let succeeded: [ScanItem]
    public let failures: [CleanFailure]
    public let cancelled: Bool
    public let abortedReason: String?
    public let journalDegraded: Bool

    public init(
        runID: UUID,
        ruleID: String,
        mode: DeletionMode,
        startedAt: Date,
        finishedAt: Date,
        trashedBytes: Int64,
        deletedBytes: Int64,
        succeeded: [ScanItem],
        failures: [CleanFailure],
        cancelled: Bool,
        abortedReason: String?,
        journalDegraded: Bool
    ) {
        self.runID = runID
        self.ruleID = ruleID
        self.mode = mode
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.trashedBytes = trashedBytes
        self.deletedBytes = deletedBytes
        self.succeeded = succeeded
        self.failures = failures
        self.cancelled = cancelled
        self.abortedReason = abortedReason
        self.journalDegraded = journalDegraded
    }
}

public enum EntryState: String, Codable, Sendable {
    case pending
    case completed
    case failed
    case aborted
    case uncertain
    case partiallyDeleted
}

public struct JournalEntry: Codable, Sendable, Equatable {
    public let runID: UUID
    public let seq: Int
    public let ruleID: String
    public let mode: DeletionMode
    public let sourcePath: String
    public var trashPath: String?
    public let identity: ItemIdentity
    public let allocatedBytes: Int64
    public var state: EntryState
    public let createdAt: Date

    public init(
        runID: UUID, seq: Int, ruleID: String, mode: DeletionMode,
        sourcePath: String, trashPath: String?, identity: ItemIdentity,
        allocatedBytes: Int64, state: EntryState, createdAt: Date
    ) {
        self.runID = runID
        self.seq = seq
        self.ruleID = ruleID
        self.mode = mode
        self.sourcePath = sourcePath
        self.trashPath = trashPath
        self.identity = identity
        self.allocatedBytes = allocatedBytes
        self.state = state
        self.createdAt = createdAt
    }
}

public struct CleanRun: Sendable {
    public let runID: UUID
    public let startedAt: Date
    public let mode: DeletionMode
    public let entries: [JournalEntry]
    public let damagedLines: Int

    public init(runID: UUID, startedAt: Date, mode: DeletionMode, entries: [JournalEntry], damagedLines: Int) {
        self.runID = runID
        self.startedAt = startedAt
        self.mode = mode
        self.entries = entries
        self.damagedLines = damagedLines
    }
}

public struct UndoReport: Sendable {
    public let runID: UUID
    public let restored: [URL]
    public let conflicts: [URL]
    public let missingInTrash: [URL]
    public let permanent: [URL]
    public let uncertain: [URL]
    public let damagedLines: Int

    public init(
        runID: UUID, restored: [URL], conflicts: [URL], missingInTrash: [URL],
        permanent: [URL], uncertain: [URL], damagedLines: Int
    ) {
        self.runID = runID
        self.restored = restored
        self.conflicts = conflicts
        self.missingInTrash = missingInTrash
        self.permanent = permanent
        self.uncertain = uncertain
        self.damagedLines = damagedLines
    }
}

public protocol Journaling: Sendable {
    func begin(runID: UUID, entries: [JournalEntry]) throws
    func settle(runID: UUID, seq: Int, state: EntryState, trashPath: URL?) throws
    func reconcile(now: Date) throws -> [JournalEntry]
    func runs() throws -> [CleanRun]
    func entries(runID: UUID) throws -> [JournalEntry]
    func prune(keepRuns: Int, olderThan: TimeInterval, now: Date) throws
}

public protocol Trashing: Sendable {
    func trash(_ url: URL) throws -> URL
}

public protocol Cleaning: Sendable {
    func clean(_ plan: CleanPlan, runID: UUID, progress: @Sendable (CleanProgress) -> Void) async -> CleanReport
}

public protocol Undoing: Sendable {
    func undo(runID: UUID) async -> UndoReport
}
