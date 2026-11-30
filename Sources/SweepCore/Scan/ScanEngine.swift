import Darwin
import Foundation

public protocol Scanning: Sendable {
    func scan(rules: [Rule]) -> AsyncThrowingStream<ScanEvent, Error>
}

public struct ScanEngine: Scanning {
    private let policy: PathPolicy
    private let clock: Clock
    private let calculator = SizeCalculator()

    public init(policy: PathPolicy, clock: @escaping Clock = { Date() }) {
        self.policy = policy
        self.clock = clock
    }

    public func scan(rules: [Rule]) -> AsyncThrowingStream<ScanEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let startedAt = clock()
                    // Measure duration with a monotonic wall clock rather than the injected clock:
                    // a fixed clock otherwise yields a negative duration_ms.
                    let measureStart = Date()
                    let registry = InodeRegistry()
                    var items: [ScanItem] = []
                    var warnings: [ScanWarning] = []

                    for rule in rules {
                        try Task.checkCancellation()

                        if rule.kind == .largeFiles {
                            let found = largeFiles(for: rule, warnings: &warnings) {
                                continuation.yield(.progress($0))
                            }
                            items.append(contentsOf: found)
                            continuation.yield(.progress(ScanProgress(
                                ruleID: rule.id, processedItems: found.count,
                                bytes: found.reduce(0) { $0 + $1.allocatedBytes })))
                            continue
                        }

                        if rule.kind == .bundle {
                            let output = BundleScanner(policy: policy, now: startedAt)
                                .scan(rule: rule, registry: registry) {
                                    continuation.yield(.progress($0))
                                }
                            items.append(contentsOf: output.items)
                            warnings.append(contentsOf: output.warnings)
                            continuation.yield(.progress(ScanProgress(
                                ruleID: rule.id, processedItems: output.items.count,
                                bytes: output.items.reduce(0) { $0 + $1.allocatedBytes })))
                            continue
                        }

                        let candidates = candidateURLs(for: rule, warnings: &warnings)
                        var processed = 0
                        var bytes: Int64 = 0
                        var lastEmit = Date.distantPast

                        for candidate in candidates {
                            try Task.checkCancellation()

                            guard let measurement = calculator.measure(candidate, registry: registry) else {
                                warnings.append(ScanWarning(
                                    ruleID: rule.id, path: candidate.path, code: .permissionDenied))
                                continue
                            }

                            processed += 1
                            bytes += measurement.allocatedBytes

                            if measurement.permissionDenied {
                                warnings.append(ScanWarning(
                                    ruleID: rule.id, path: candidate.path, code: deniedCode(for: candidate)))
                            }

                            switch filter(
                                for: candidate, measurement: measurement, rule: rule, now: startedAt) {
                            case .exclude(let warning):
                                if let warning { warnings.append(warning) }
                                continue
                            case .include:
                                break
                            }

                            items.append(ScanItem(
                                ruleID: rule.id,
                                url: candidate,
                                isDirectory: measurement.isDirectory,
                                allocatedBytes: measurement.allocatedBytes,
                                fileCount: measurement.fileCount,
                                newestMTime: measurement.newestMTime,
                                identity: measurement.identity
                            ))

                            if Date().timeIntervalSince(lastEmit) > 0.1 {
                                lastEmit = Date()
                                continuation.yield(.progress(ScanProgress(
                                    ruleID: rule.id, processedItems: processed, bytes: bytes,
                                    currentPath: PathUtils.normalize(candidate.path))))
                            }
                        }

                        continuation.yield(.progress(ScanProgress(
                            ruleID: rule.id, processedItems: processed, bytes: bytes)))
                    }

                    items.sort { ($0.ruleID, $0.url.path) < ($1.ruleID, $1.url.path) }
                    warnings.sort {
                        ($0.ruleID, $0.path, $0.code.rawValue) < ($1.ruleID, $1.path, $1.code.rawValue)
                    }

                    let report = ScanReport(
                        startedAt: startedAt,
                        duration: Date().timeIntervalSince(measureStart),
                        items: items,
                        warnings: warnings,
                        state: .complete
                    )
                    continuation.yield(.finished(report))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Filtering

    private enum FilterOutcome {
        case include
        case exclude(ScanWarning?)
    }

    private func filter(
        for url: URL,
        measurement: Measurement,
        rule: Rule,
        now: Date
    ) -> FilterOutcome {
        let path = PathUtils.normalize(url.path)

        for exclude in rule.exclude {
            let pattern = PathUtils.expand(exclude, home: policy.home)
            if (try? Glob.parse(pattern))?.matches(path) == true { return .exclude(nil) }
        }

        if measurement.allocatedBytes < rule.minSizeBytes {
            return .exclude(ScanWarning(ruleID: rule.id, path: path, code: .tooSmallSkipped))
        }
        if rule.minAgeDays > 0 {
            let oldestAllowed = now.addingTimeInterval(-TimeInterval(rule.minAgeDays) * 86_400)
            if measurement.newestMTime > oldestAllowed {
                return .exclude(ScanWarning(ruleID: rule.id, path: path, code: .tooRecentSkipped))
            }
        }

        switch policy.verdict(
            for: url, rule: rule, newestMTime: measurement.newestMTime, now: now) {
        case .allowed:
            return .include
        case .denied(.tooRecent):
            return .exclude(ScanWarning(ruleID: rule.id, path: path, code: .tooRecentSkipped))
        case .denied(.symlinkInPath):
            return .exclude(ScanWarning(ruleID: rule.id, path: path, code: .symlinkSkipped))
        case .denied(.immutableFlags):
            return .exclude(ScanWarning(ruleID: rule.id, path: path, code: .immutableSkipped))
        case .denied:
            return .exclude(nil)
        }
    }

    private func candidateURLs(for rule: Rule, warnings: inout [ScanWarning]) -> [URL] {
        var result: [URL] = []
        // For privacy rules, a missing sidecar (`-wal`, `-shm`) or an unused browser
        // is not a problem, so rootMissing stays silent. Access denials still warn.
        let reportsMissing = rule.kind != .privacy

        for pattern in policy.rootPatterns(for: rule) {
            guard let glob = try? Glob.parse(pattern) else { continue }
            let components = pattern.split(separator: "/").map(String.init)
            let literalCount = components.prefix { !$0.contains("*") }.count

            // A rule may point at a specific file (browser history) or a directory.
            if literalCount == components.count {
                let path = "/" + components.joined(separator: "/")
                var info = stat()
                if lstat(path, &info) == 0, glob.matches(path) {
                    result.append(URL(fileURLWithPath: path))
                } else {
                    let code = scanErrorCode(path)
                    if reportsMissing || code != .rootMissing {
                        warnings.append(ScanWarning(ruleID: rule.id, path: path, code: code))
                    }
                }
                continue
            }

            let startPath = "/" + components.prefix(literalCount).joined(separator: "/")
            var info = stat()
            guard lstat(startPath, &info) == 0,
                  (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFDIR) else {
                let code = scanErrorCode(startPath)
                if reportsMissing || code != .rootMissing {
                    warnings.append(ScanWarning(ruleID: rule.id, path: startPath, code: code))
                }
                continue
            }

            walk(
                directory: URL(fileURLWithPath: startPath, isDirectory: true),
                remaining: Array(components.dropFirst(literalCount)),
                glob: glob,
                into: &result
            )
        }
        return result.sorted { $0.path < $1.path }
    }

    private func walk(directory: URL, remaining: [String], glob: Glob, into result: inout [URL]) {
        guard let segment = remaining.first else { return }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )) ?? []

        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = child.lastPathComponent
            guard segment == "*" || name == segment else { continue }

            if remaining.count == 1 {
                if glob.matches(child.path) { result.append(child) }
            } else if isRealDirectory(child) {
                walk(directory: child, remaining: Array(remaining.dropFirst()), glob: glob, into: &result)
            }
        }
    }

    /// TCC-protected roots are distinguished from a plain permission denial:
    /// the user needs to grant access, not fix permissions.
    private func isTCCProtected(_ path: String) -> Bool {
        let roots = [
            "~/Downloads", "~/Desktop", "~/Documents", "~/Pictures",
            "~/Music", "~/Movies", "~/Library/Mobile Documents",
            "~/Library/Safari", "~/Library/Cookies",
            "~/Library/Containers/com.apple.Safari",
        ].map { PathUtils.expand($0, home: policy.home) }
        return roots.contains { PathUtils.isInside(path, $0) }
    }

    private func deniedCode(for url: URL) -> WarningCode {
        isTCCProtected(PathUtils.normalize(url.path)) ? .blockedByTCC : .permissionDenied
    }

    /// An `lstat` error for a non-root path: access or absence.
    private func scanErrorCode(_ path: String) -> WarningCode {
        guard errno == EACCES || errno == EPERM else { return .rootMissing }
        return isTCCProtected(path) ? .blockedByTCC : .permissionDenied
    }

    /// Large files: walk the roots, filter by size and age, and keep the top N by size.
    private func largeFiles(
        for rule: Rule,
        warnings: inout [ScanWarning],
        progress: (ScanProgress) -> Void
    ) -> [ScanItem] {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
            .fileSizeKey, .contentModificationDateKey,
        ]
        var found: [ScanItem] = []
        var foundBytes: Int64 = 0
        var lastEmit = Date.distantPast
        let now = clock()

        for pattern in policy.rootPatterns(for: rule) {
            guard let glob = try? Glob.parse(pattern) else { continue }
            let components = pattern.split(separator: "/").map(String.init)
            let literalCount = components.prefix { !$0.contains("*") }.count
            let startPath = "/" + components.prefix(literalCount).joined(separator: "/")
            guard let enumerator = FileManager.default.enumerator(
                at: URL(fileURLWithPath: startPath),
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in true }
            ) else {
                warnings.append(ScanWarning(ruleID: rule.id, path: startPath, code: .rootMissing))
                continue
            }

            while let url = enumerator.nextObject() as? URL {
                if Date().timeIntervalSince(lastEmit) > 0.1 {
                    lastEmit = Date()
                    progress(ScanProgress(
                        ruleID: rule.id, processedItems: found.count, bytes: foundBytes,
                        currentPath: PathUtils.normalize(url.path)))
                }

                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true { continue }
                guard values?.isRegularFile == true, glob.matches(url.path) else { continue }

                let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
                guard size >= rule.minSizeBytes else { continue }

                let modified = values?.contentModificationDate ?? .distantPast
                if rule.minAgeDays > 0,
                   modified > now.addingTimeInterval(-TimeInterval(rule.minAgeDays) * 86_400) {
                    continue
                }
                guard case .allowed = policy.verdict(
                    for: url, rule: rule, newestMTime: modified, now: now, mode: .reportOnly),
                    let identity = policy.identity(of: url) else { continue }

                found.append(ScanItem(
                    ruleID: rule.id, url: url, isDirectory: false,
                    allocatedBytes: size, fileCount: 1, newestMTime: modified, identity: identity))
                foundBytes += size
            }
        }

        return Array(found.sorted { $0.allocatedBytes > $1.allocatedBytes }
            .prefix(rule.limit ?? 200))
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFDIR)
    }
}
