import Foundation

public enum ContainerRuntime: String, Sendable, CaseIterable {
    case docker
    case colima
    case orbStack
    case podman
}

public enum DevStatus: String, Sendable, CaseIterable {
    case merged
    case stale
    case dirty
    case detached
    case active
    case unknown
}

public enum DevRecommendation: String, Sendable {
    case mergedClean
    case staleClean
    case dirty
    case unmerged
    case active
    case detached
    case unknown
    case runtimeData
    case runtimePrunable
    case appCache
}

public enum DevFindingKind: Sendable, Equatable {
    case runtime(ContainerRuntime)
    case appContainer(bundleID: String)
    case worktree(mainRepo: URL)
}

public enum DevScanSource: String, Sendable, CaseIterable {
    case docker
    case colima
    case orbStack
    case podman
    case appContainers
    case worktrees
}

public enum DevScanPhase: String, Sendable {
    case runtimes
    case appContainers
    case worktrees
}

public enum PruneDisabledReason: String, Sendable, Equatable {
    case cliMissing
    case dockerContextMismatch
    case daemonUnavailable
    case unsupportedRuntime
    case dataPathMissing
}

public enum DevCleanDisabledReason: String, Sendable, Equatable {
    case permissionDenied
    case protectedPath
    case gitUnavailable
    case unknownGitStatus
    case malformedWorktree
}

public struct PruneTarget: Sendable, Equatable {
    public let runtime: ContainerRuntime
    public let context: String?
    public let endpoint: String?
    public let operatingSystem: String?

    public init(
        runtime: ContainerRuntime,
        context: String?,
        endpoint: String?,
        operatingSystem: String?
    ) {
        self.runtime = runtime
        self.context = context
        self.endpoint = endpoint
        self.operatingSystem = operatingSystem
    }
}

public enum PruneAvailability: Sendable, Equatable {
    case available(PruneTarget)
    case disabled(PruneDisabledReason, PruneTarget?)
}

public struct DevFinding: Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: DevFindingKind
    public let url: URL
    public let allocatedBytes: Int64
    public let cacheBytes: Int64?
    public let branch: String?
    public let lastCommit: Date?
    public let statuses: Set<DevStatus>
    public let recommendation: DevRecommendation
    public let canCleanCache: Bool
    public let canCleanWorktree: Bool
    public let cleanDisabledReason: DevCleanDisabledReason?
    public let pruneAvailability: PruneAvailability?
    public let recognizedWorktree: RecognizedWorktree?

    public init(
        id: String,
        kind: DevFindingKind,
        url: URL,
        allocatedBytes: Int64,
        cacheBytes: Int64? = nil,
        branch: String? = nil,
        lastCommit: Date? = nil,
        statuses: Set<DevStatus> = [],
        recommendation: DevRecommendation,
        canCleanCache: Bool = false,
        canCleanWorktree: Bool = false,
        cleanDisabledReason: DevCleanDisabledReason? = nil,
        pruneAvailability: PruneAvailability? = nil,
        recognizedWorktree: RecognizedWorktree? = nil
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.allocatedBytes = allocatedBytes
        self.cacheBytes = cacheBytes
        self.branch = branch
        self.lastCommit = lastCommit
        self.statuses = statuses
        self.recommendation = recommendation
        self.canCleanCache = canCleanCache
        self.canCleanWorktree = canCleanWorktree
        self.cleanDisabledReason = cleanDisabledReason
        self.pruneAvailability = pruneAvailability
        self.recognizedWorktree = recognizedWorktree
    }
}

public enum DevScanIssueReason: String, Sendable {
    case permissionDenied
    case gitUnavailable
    case malformedWorktree
    case runtimeUnavailable
    case dockerContextMismatch
}

public struct DevScanIssue: Identifiable, Sendable, Equatable {
    public let id: String
    public let source: DevScanSource
    public let path: URL?
    public let reason: DevScanIssueReason

    public init(id: String, source: DevScanSource, path: URL?, reason: DevScanIssueReason) {
        self.id = id
        self.source = source
        self.path = path
        self.reason = reason
    }
}

public struct DevScanResult: Sendable, Equatable {
    public let findings: [DevFinding]
    public let issues: [DevScanIssue]

    public init(findings: [DevFinding], issues: [DevScanIssue]) {
        self.findings = findings
        self.issues = issues
    }
}

public enum DevScanEvent: Sendable {
    case progress(phase: DevScanPhase, currentPath: String?, found: Int)
    case cancelled
    case finished(DevScanResult)
}

public protocol DevScanning: Sendable {
    func scan(
        roots: [URL],
        isCancelled: @escaping @Sendable () -> Bool
    ) -> AsyncThrowingStream<DevScanEvent, Error>
}

public struct DockerContextInfo: Sendable, Equatable {
    public let context: String
    public let endpoint: String
    public let daemonRunning: Bool
    public let operatingSystem: String?
    public let binary: URL?

    public init(
        context: String,
        endpoint: String,
        daemonRunning: Bool,
        operatingSystem: String?,
        binary: URL?
    ) {
        self.context = context
        self.endpoint = endpoint
        self.daemonRunning = daemonRunning
        self.operatingSystem = operatingSystem
        self.binary = binary
    }
}

public enum DevRoots {
    public static func defaults(home: URL) -> [URL] {
        ["dev", "Developer", "Projects", "src", "code", "workspace", "repos", "git"]
            .map { home.appendingPathComponent($0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

public protocol GitRunning: Sendable {
    func run(_ arguments: [String], in directory: URL) async -> GitResult
}

public struct GitResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public struct ProcessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public protocol ProcessRunning: Sendable {
    func run(executable: URL, arguments: [String], timeout: TimeInterval) async -> ProcessResult
}

public protocol ExecutableLocating: Sendable {
    func locate(_ name: String) -> URL?
}

public protocol DockerContextProbing: Sendable {
    func probe() async -> DockerContextInfo?
}

public struct PruneResult: Sendable, Equatable {
    public let runtime: ContainerRuntime
    public let target: PruneTarget
    public let command: String
    public let exitCode: Int32?
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public let error: String?

    public init(
        runtime: ContainerRuntime,
        target: PruneTarget,
        command: String,
        exitCode: Int32?,
        stdout: String,
        stderr: String,
        timedOut: Bool,
        error: String?
    ) {
        self.runtime = runtime
        self.target = target
        self.command = command
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.error = error
    }
}

public protocol ContainerPruneRunning: Sendable {
    func prune(_ runtime: ContainerRuntime, target: PruneTarget) async -> PruneResult
}
