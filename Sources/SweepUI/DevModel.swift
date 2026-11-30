import Foundation
import Observation
import SweepCore

@MainActor
@Observable
final class DevModel {
    enum State: Equatable {
        case idle
        case scanning
        case loaded
        case failed(String)
    }

    let roots: [URL]
    let scanner: any DevScanning
    let cleanup: SpaceCleanupModel

    private(set) var state: State = .idle
    private(set) var findings: [DevFinding] = []
    private(set) var issues: [DevScanIssue] = []
    private(set) var progress: (phase: DevScanPhase, path: String?, found: Int)?
    var selection: Set<String> = []
    private(set) var needsRefresh = false

    private var scanTask: Task<Void, Never>?
    private var cancellation: DevCancellationFlag?

    init(
        roots: [URL],
        scanner: any DevScanning,
        cleanup: SpaceCleanupModel
    ) {
        self.roots = roots
        self.scanner = scanner
        self.cleanup = cleanup
    }

    var selectedBytes: Int64 {
        findings
            .filter { selection.contains($0.id) }
            .reduce(0) { $0 + ($1.cacheBytes ?? $1.allocatedBytes) }
    }

    var scanTotalBytes: Int64 {
        findings.reduce(0) { $0 + $1.allocatedBytes }
    }

    func scanIfNeeded() {
        guard state == .idle || needsRefresh else { return }
        scan()
    }

    func scan() {
        cancel()
        state = .scanning
        progress = (phase: .runtimes, path: nil, found: 0)
        let flag = DevCancellationFlag()
        cancellation = flag
        let scanner = scanner
        let roots = roots

        scanTask = Task { [weak self] in
            do {
                for try await event in scanner.scan(
                    roots: roots,
                    isCancelled: { flag.isCancelled }) {
                    guard let self, !Task.isCancelled else { return }
                    switch event {
                    case .progress(let phase, let path, let found):
                        self.progress = (phase, path, found)
                    case .cancelled:
                        self.state = self.findings.isEmpty && self.issues.isEmpty
                            ? .idle : .loaded
                        self.progress = nil
                        self.scanTask = nil
                        self.cancellation = nil
                        return
                    case .finished(let result):
                        self.findings = result.findings
                        self.issues = result.issues
                        self.selection = self.selection.intersection(
                            Set(result.findings.map(\.id)))
                        self.state = .loaded
                        self.progress = nil
                        self.needsRefresh = false
                        self.scanTask = nil
                        self.cancellation = nil
                        return
                    }
                }
            } catch {
                guard let self else { return }
                self.state = .failed(String(describing: error))
                self.progress = nil
                self.scanTask = nil
                self.cancellation = nil
            }
        }
    }

    func cancel() {
        cancellation?.cancel()
        scanTask?.cancel()
        scanTask = nil
        cancellation = nil
        if state == .scanning {
            state = findings.isEmpty && issues.isEmpty ? .idle : .loaded
            progress = nil
        }
    }

    func canSelect(_ finding: DevFinding) -> Bool {
        switch finding.kind {
        case .runtime:
            return false
        case .appContainer:
            return finding.canCleanCache
        case .worktree:
            return finding.canCleanWorktree
        }
    }

    func toggle(_ finding: DevFinding) {
        guard canSelect(finding) else { return }
        if selection.contains(finding.id) {
            selection.remove(finding.id)
        } else {
            selection.insert(finding.id)
        }
    }

    func selectAll() {
        selection = Set(findings.filter(canSelect).map(\.id))
    }

    func clearSelection() {
        selection = []
    }

    func cleanupItems() -> [SpaceCleanItem] {
        let selected = findings.filter { selection.contains($0.id) }
        return selected.compactMap { finding in
            switch finding.kind {
            case .runtime:
                return nil
            case .appContainer:
                let cacheURL = finding.url.appendingPathComponent("Data/Library/Caches")
                return spaceItem(
                    url: cacheURL, context: .containerCache,
                    warnings: [.containerCache])
            case .worktree:
                guard let token = finding.recognizedWorktree else { return nil }
                var warnings: Set<SpaceCleanWarning> = []
                if finding.statuses.contains(.dirty) { warnings.insert(.worktreeDirty) }
                if finding.statuses.contains(.detached) { warnings.insert(.worktreeDetached) }
                if finding.statuses.contains(.active) { warnings.insert(.worktreeActive) }
                if !finding.statuses.contains(.merged) { warnings.insert(.worktreeUnmerged) }
                return spaceItem(
                    url: finding.url, context: .worktree(token),
                    warnings: warnings)
            }
        }
    }

    func refreshAfterCleanup(paths: Set<String>) {
        let normalized = paths.map { PathUtils.normalize($0) }
        findings.removeAll { finding in
            let path = PathUtils.normalize(finding.url.path)
            return normalized.contains(where: { PathUtils.isInside(path, $0) })
        }
        selection = selection.intersection(Set(findings.map(\.id)))
        needsRefresh = true
    }

    private func spaceItem(
        url: URL,
        context: SpaceDeletionContext,
        warnings: Set<SpaceCleanWarning> = []
    ) -> SpaceCleanItem? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let measurement = SizeCalculator().measure(url, registry: InodeRegistry())
        guard let measurement else { return nil }
        return SpaceCleanItem(
            url: url,
            isDirectory: measurement.isDirectory,
            allocatedBytes: measurement.allocatedBytes,
            fileCount: measurement.fileCount,
            newestMTime: measurement.newestMTime,
            identity: measurement.identity,
            context: context,
            warnings: warnings)
    }
}

private final class DevCancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
