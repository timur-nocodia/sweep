import Foundation

public struct SystemDevScanner: DevScanning {
    private let home: URL
    private let git: any GitRunning
    private let docker: any DockerContextProbing
    private let process: any ProcessRunning
    private let executables: any ExecutableLocating
    private let calculator: SizeCalculator

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        git: any GitRunning,
        docker: any DockerContextProbing,
        process: any ProcessRunning,
        executables: any ExecutableLocating,
        sizeCalculator: SizeCalculator = .init()
    ) {
        self.home = home
        self.git = git
        self.docker = docker
        self.process = process
        self.executables = executables
        self.calculator = sizeCalculator
    }

    public func scan(
        roots: [URL],
        isCancelled: @escaping @Sendable () -> Bool
    ) -> AsyncThrowingStream<DevScanEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                var findings: [DevFinding] = []
                var issues: [DevScanIssue] = []

                // MARK: container runtimes
                continuation.yield(.progress(phase: .runtimes, currentPath: nil, found: 0))
                let dockerPath = home.appendingPathComponent(
                    "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
                if FileManager.default.fileExists(atPath: dockerPath.path) {
                    if let measurement = measure(dockerPath) {
                        let availability = await dockerAvailability()
                        findings.append(DevFinding(
                            id: "runtime:docker",
                            kind: .runtime(.docker),
                            url: dockerPath,
                            allocatedBytes: measurement.allocatedBytes,
                            recommendation: {
                                if case .available = availability { return .runtimePrunable }
                                return .runtimeData
                            }(),
                            pruneAvailability: availability))
                    }
                }

                let colimaURLs = [
                    home.appendingPathComponent(".colima"),
                    home.appendingPathComponent(".lima/colima"),
                ]
                if let runtime = runtimeFinding(
                    runtime: .colima,
                    urls: colimaURLs,
                    availability: .disabled(.unsupportedRuntime, nil)) {
                    findings.append(runtime)
                }

                let orb = home.appendingPathComponent(".orbstack")
                if let runtime = runtimeFinding(
                    runtime: .orbStack,
                    urls: [orb],
                    availability: .disabled(.unsupportedRuntime, nil)) {
                    findings.append(runtime)
                }

                let podmanPath = home.appendingPathComponent(".local/share/containers")
                if FileManager.default.fileExists(atPath: podmanPath.path),
                   let measurement = measure(podmanPath) {
                    let availability = await podmanAvailability()
                    findings.append(DevFinding(
                        id: "runtime:podman",
                        kind: .runtime(.podman),
                        url: podmanPath,
                        allocatedBytes: measurement.allocatedBytes,
                        recommendation: {
                            if case .available = availability { return .runtimePrunable }
                            return .runtimeData
                        }(),
                        pruneAvailability: availability))
                }

                if isCancelled() || Task.isCancelled {
                    continuation.yield(.cancelled); continuation.finish(); return
                }

                // MARK: app containers
                continuation.yield(.progress(phase: .appContainers, currentPath: nil, found: findings.count))
                let containersRoot = home.appendingPathComponent("Library/Containers")
                if let children = try? FileManager.default.contentsOfDirectory(
                    at: containersRoot, includingPropertiesForKeys: nil, options: []) {
                    for child in children {
                        if isCancelled() || Task.isCancelled {
                            continuation.yield(.cancelled); continuation.finish(); return
                        }
                        var info = stat()
                        guard lstat(child.path, &info) == 0 else { continue }
                        if (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFLNK) { continue }
                        guard (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFDIR) else { continue }

                        guard let total = measure(child) else {
                            issues.append(DevScanIssue(
                                id: "container:\(child.path)",
                                source: .appContainers,
                                path: child,
                                reason: .permissionDenied))
                            continue
                        }
                        let cacheURL = child.appendingPathComponent(
                            "Data/Library/Caches")
                        var cacheBytes: Int64 = 0
                        var cacheReadable = false
                        if let cache = measure(cacheURL) {
                            cacheBytes = cache.allocatedBytes
                            cacheReadable = !cache.permissionDenied
                        }
                        guard cacheBytes > 0 else { continue }
                        if total.permissionDenied || !cacheReadable {
                            issues.append(DevScanIssue(
                                id: "container:\(child.path)",
                                source: .appContainers,
                                path: child,
                                reason: .permissionDenied))
                        }
                        findings.append(DevFinding(
                            id: "container:\(child.path)",
                            kind: .appContainer(bundleID: child.lastPathComponent),
                            url: child,
                            allocatedBytes: total.allocatedBytes,
                            cacheBytes: cacheBytes,
                            recommendation: .appCache,
                            canCleanCache: cacheReadable && !total.permissionDenied,
                            cleanDisabledReason: cacheReadable && !total.permissionDenied
                                ? nil : .permissionDenied))
                        continuation.yield(.progress(
                            phase: .appContainers, currentPath: child.path,
                            found: findings.count))
                    }
                } else if FileManager.default.fileExists(atPath: containersRoot.path) {
                    issues.append(DevScanIssue(
                        id: "appContainers:denied",
                        source: .appContainers,
                        path: containersRoot,
                        reason: .permissionDenied))
                }

                if isCancelled() || Task.isCancelled {
                    continuation.yield(.cancelled); continuation.finish(); return
                }

                // MARK: worktrees
                continuation.yield(.progress(phase: .worktrees, currentPath: nil, found: findings.count))
                var visited = Set<String>()
                for root in roots {
                    guard FileManager.default.fileExists(atPath: root.path) else { continue }
                    let enumerator = FileManager.default.enumerator(
                        at: root,
                        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                        options: [],
                        errorHandler: { _, _ in true })
                    while let url = enumerator?.nextObject() as? URL {
                        if isCancelled() || Task.isCancelled {
                            continuation.yield(.cancelled); continuation.finish(); return
                        }
                        let depth = url.pathComponents.count - root.pathComponents.count
                        if depth > 8 {
                            enumerator?.skipDescendants()
                            continue
                        }
                        let name = url.lastPathComponent
                        let skipNames: Set<String> = [
                            "node_modules", ".build", "build", "target", "DerivedData",
                            "Pods", ".venv", "venv", "dist", ".next", "vendor", "Library",
                            ".Trash", ".git",
                        ]
                        let values = try? url.resourceValues(forKeys: [
                            .isDirectoryKey, .isSymbolicLinkKey,
                        ])
                        if values?.isSymbolicLink == true {
                            continue
                        }
                        if values?.isDirectory == true, skipNames.contains(name) {
                            enumerator?.skipDescendants()
                            continue
                        }
                        guard name == ".git", values?.isDirectory != true else { continue }
                        guard let info = WorktreeMarker.info(root: url.deletingLastPathComponent()) else {
                            issues.append(DevScanIssue(
                                id: "worktree:\(url.path)",
                                source: .worktrees,
                                path: url,
                                reason: .malformedWorktree))
                            continue
                        }
                        guard !visited.contains(info.root.path) else { continue }
                        visited.insert(info.root.path)
                        guard let measurement = measure(info.root) else {
                            issues.append(DevScanIssue(
                                id: "worktree:\(info.root.path)",
                                source: .worktrees,
                                path: info.root,
                                reason: .permissionDenied))
                            continue
                        }
                        let status = await worktreeStatus(info: info, now: Date())
                        findings.append(DevFinding(
                            id: "worktree:\(info.root.path)",
                            kind: .worktree(mainRepo: info.mainRepo),
                            url: info.root,
                            allocatedBytes: measurement.allocatedBytes,
                            branch: info.branch,
                            lastCommit: status.lastCommit,
                            statuses: status.statuses,
                            recommendation: status.recommendation,
                            canCleanWorktree: status.canClean,
                            cleanDisabledReason: status.disabledReason,
                            recognizedWorktree: RecognizedWorktree(root: info.root)))
                        continuation.yield(.progress(
                            phase: .worktrees, currentPath: info.root.path,
                            found: findings.count))
                    }
                }

                findings.sort {
                    if $0.allocatedBytes != $1.allocatedBytes {
                        return $0.allocatedBytes > $1.allocatedBytes
                    }
                    return $0.url.path < $1.url.path
                }
                continuation.yield(.finished(DevScanResult(
                    findings: findings, issues: issues)))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Helpers

    private func measure(_ url: URL) -> Measurement? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let registry = InodeRegistry()
        return calculator.measure(url, registry: registry)
    }

    private func runtimeFinding(
        runtime: ContainerRuntime,
        urls: [URL],
        availability: PruneAvailability
    ) -> DevFinding? {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return nil }
        var bytes: Int64 = 0
        for url in existing {
            if let measurement = measure(url) {
                bytes += measurement.allocatedBytes
            }
        }
        guard bytes > 0 else { return nil }
        return DevFinding(
            id: "runtime:\(runtime.rawValue)",
            kind: .runtime(runtime),
            url: existing[0],
            allocatedBytes: bytes,
            recommendation: .runtimeData,
            pruneAvailability: availability)
    }

    private func dockerAvailability() async -> PruneAvailability {
        guard executables.locate("docker") != nil else {
            return .disabled(.cliMissing, nil)
        }
        guard let info = await docker.probe() else {
            return .disabled(.daemonUnavailable, nil)
        }
        let target = PruneTarget(
            runtime: .docker,
            context: info.context,
            endpoint: info.endpoint,
            operatingSystem: info.operatingSystem)
        guard info.daemonRunning else {
            return .disabled(.daemonUnavailable, target)
        }
        let os = (info.operatingSystem ?? "").lowercased()
        let endpoint = info.endpoint.lowercased()
        let contextOkay = info.context == "desktop-linux"
            || info.context == "default"
            || endpoint.contains("/.docker/run/")
        guard os.hasPrefix("docker desktop"), contextOkay else {
            return .disabled(.dockerContextMismatch, target)
        }
        return .available(target)
    }

    private func podmanAvailability() async -> PruneAvailability {
        guard let podman = executables.locate("podman") else {
            return .disabled(.cliMissing, nil)
        }
        let result = await process.run(
            executable: podman,
            arguments: ["info", "--format", "{{.Host.Store.GraphRoot}}"],
            timeout: 10)
        let target = PruneTarget(
            runtime: .podman, context: nil, endpoint: nil, operatingSystem: nil)
        guard result.exitCode == 0, !result.timedOut else {
            return .disabled(.daemonUnavailable, target)
        }
        return .available(target)
    }

    private struct WorktreeStatus {
        let lastCommit: Date?
        let statuses: Set<DevStatus>
        let recommendation: DevRecommendation
        let canClean: Bool
        let disabledReason: DevCleanDisabledReason?
    }

    private func worktreeStatus(info: WorktreeInfo, now: Date) async -> WorktreeStatus {
        let statusResult = await git.run(["status", "--porcelain"], in: info.root)
        let logResult = await git.run(["log", "-1", "--format=%ct"], in: info.root)
        if statusResult.timedOut || logResult.timedOut {
            return WorktreeStatus(
                lastCommit: nil, statuses: [.unknown], recommendation: .unknown,
                canClean: false, disabledReason: .gitUnavailable)
        }
        if statusResult.exitCode != 0 {
            return WorktreeStatus(
                lastCommit: nil, statuses: [.unknown], recommendation: .unknown,
                canClean: false, disabledReason: .gitUnavailable)
        }
        let dirty = !statusResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let lastCommit = TimeInterval(
            logResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            .map { Date(timeIntervalSince1970: $0) }
        let fallbackDate = (try? info.root.resourceValues(
            forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let activityDate = lastCommit ?? fallbackDate
        let stale = activityDate.map { now.timeIntervalSince($0) > 30 * 86_400 } ?? false

        var statuses: Set<DevStatus> = []
        if dirty { statuses.insert(.dirty) }
        if info.isDetached { statuses.insert(.detached) }
        statuses.insert(stale ? .stale : .active)

        var merged = false
        if let branchRef = info.branchRef {
            guard let defaultRef = await defaultBranch(in: info.mainRepo) else {
                return WorktreeStatus(
                    lastCommit: lastCommit, statuses: [.unknown],
                    recommendation: .unknown, canClean: false,
                    disabledReason: .unknownGitStatus)
            }
            let result = await git.run(
                ["merge-base", "--is-ancestor", branchRef, defaultRef],
                in: info.mainRepo)
            if result.timedOut {
                return WorktreeStatus(
                    lastCommit: lastCommit, statuses: [.unknown],
                    recommendation: .unknown, canClean: false,
                    disabledReason: .unknownGitStatus)
            }
            merged = result.exitCode == 0
        }
        if merged { statuses.insert(.merged) }

        let recommendation: DevRecommendation
        if dirty { recommendation = .dirty }
        else if info.isDetached { recommendation = .detached }
        else if merged { recommendation = .mergedClean }
        else if stale { recommendation = .staleClean }
        else { recommendation = .unmerged }

        return WorktreeStatus(
            lastCommit: lastCommit,
            statuses: statuses,
            recommendation: recommendation,
            canClean: true,
            disabledReason: nil)
    }

    private func defaultBranch(in mainRepo: URL) async -> String? {
        let origin = await git.run(
            ["symbolic-ref", "refs/remotes/origin/HEAD"], in: mainRepo)
        let trimmed = origin.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if origin.exitCode == 0, !trimmed.isEmpty {
            return trimmed
        }
        for candidate in ["refs/heads/main", "refs/heads/master"] {
            let result = await git.run(
                ["rev-parse", "--verify", candidate], in: mainRepo)
            if result.exitCode == 0, !result.timedOut {
                return candidate.replacingOccurrences(of: "refs/heads/", with: "")
            }
        }
        return nil
    }
}
