import Darwin
import Foundation

/// Uninstaller: finds `.app` in `~/Applications` and `/Applications`,
/// reads `CFBundleIdentifier`, and collects leftovers in known locations.
///
/// System-level leftovers (`/Library/LaunchDaemons`, privileged helpers)
/// appear in the report, but the policy allows them only in `reportOnly`:
/// deletion without a root helper is impossible.
struct BundleScanner: Sendable {
    struct Output: Sendable {
        let items: [ScanItem]
        let warnings: [ScanWarning]
    }

    private enum MatchStyle {
        /// The directory/file name exactly matches the bundle id.
        case exact
        /// The name without `.plist` matches the bundle id.
        case exactStem
        /// `id`, `group.id`, or `TEAMID.id`.
        case family
        /// `id`, `group.id`, `TEAMID.id`, or the subsystem `id.helper`.
        case subsystem
    }

    private struct DiscoveredApp {
        let url: URL
        let bundleID: String?
    }

    private struct LeftoverCandidate {
        let url: URL
        let style: MatchStyle
        let labels: Set<String>
    }

    private let policy: PathPolicy
    private let calculator = SizeCalculator()
    private let now: Date

    init(policy: PathPolicy, now: Date) {
        self.policy = policy
        self.now = now
    }

    func scan(
        rule: Rule,
        registry: InodeRegistry,
        progress: (ScanProgress) -> Void = { _ in }
    ) -> Output {
        var warnings: [ScanWarning] = []
        let apps = discoverApps(rule: rule, warnings: &warnings)
        let candidates = discoverLeftovers()
        var claimed: Set<String> = []
        var items: [ScanItem] = []
        var scannedBytes: Int64 = 0

        func willMeasure(_ url: URL) {
            progress(ScanProgress(
                ruleID: rule.id, processedItems: items.count, bytes: scannedBytes,
                currentPath: url.path))
        }

        for app in apps {
            willMeasure(app.url)
            if let item = measure(app.url, bundleID: app.bundleID, rule: rule,
                                  registry: registry, warnings: &warnings) {
                items.append(item)
                scannedBytes += item.allocatedBytes
            }
            guard let bundleID = app.bundleID else { continue }

            for candidate in candidates {
                guard !claimed.contains(candidate.url.path),
                      matches(candidate, bundleID: bundleID) else { continue }
                claimed.insert(candidate.url.path)
                willMeasure(candidate.url)
                if let item = measure(candidate.url, bundleID: bundleID, rule: rule,
                                      registry: registry, warnings: &warnings) {
                    items.append(item)
                    scannedBytes += item.allocatedBytes
                }
            }
        }

        progress(ScanProgress(
            ruleID: rule.id, processedItems: items.count, bytes: scannedBytes))
        return Output(items: items, warnings: warnings)
    }

    // MARK: - Applications

    private func discoverApps(rule: Rule, warnings: inout [ScanWarning]) -> [DiscoveredApp] {
        var byPath: [String: DiscoveredApp] = [:]

        for directory in policy.applicationDirectories {
            for child in children(of: directory) {
                guard child.pathExtension.lowercased() == "app",
                      isRealDirectory(child) else { continue }
                let info = child.appendingPathComponent("Contents/Info.plist")
                guard FileManager.default.fileExists(atPath: info.path) else { continue }

                let bundleID = readBundleIdentifier(info)
                if bundleID == nil {
                    warnings.append(ScanWarning(
                        ruleID: rule.id, path: child.path, code: .missingBundleIdentifier))
                }
                byPath[child.path] = DiscoveredApp(url: child, bundleID: bundleID)
            }
        }
        return byPath.values.sorted { $0.url.path < $1.url.path }
    }

    private func readBundleIdentifier(_ infoPlist: URL) -> String? {
        guard let data = try? Data(contentsOf: infoPlist),
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dictionary = object as? [String: Any],
              let identifier = dictionary["CFBundleIdentifier"] as? String,
              !identifier.isEmpty else { return nil }
        return identifier
    }

    // MARK: - Leftovers

    private func discoverLeftovers() -> [LeftoverCandidate] {
        var result: [LeftoverCandidate] = []
        let directories = policy.userLeftoverDirectories + policy.systemLeftoverDirectories

        for directory in directories {
            let name = directory.lastPathComponent
            let style = matchStyle(for: directory)
            let readsLabels = name == "LaunchAgents" || name == "LaunchDaemons"

            for child in children(of: directory) {
                var labels: Set<String> = []
                if readsLabels, child.pathExtension.lowercased() == "plist" {
                    labels = launchLabels(child)
                }
                result.append(LeftoverCandidate(url: child, style: style, labels: labels))
            }
        }
        return result.sorted { $0.url.path < $1.url.path }
    }

    private func matchStyle(for directory: URL) -> MatchStyle {
        switch directory.lastPathComponent {
        case "Preferences":
            return .exactStem
        case "Group Containers":
            return .family
        case "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools":
            return .subsystem
        default:
            return .exact
        }
    }

    private func launchLabels(_ url: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dictionary = object as? [String: Any],
              let label = dictionary["Label"] as? String,
              !label.isEmpty else { return [] }
        return [label]
    }

    private func matches(_ candidate: LeftoverCandidate, bundleID: String) -> Bool {
        let name = candidate.url.lastPathComponent
        let stem = candidate.url.deletingPathExtension().lastPathComponent
        switch candidate.style {
        case .exact:
            return name == bundleID
        case .exactStem:
            return stem == bundleID
        case .family:
            return isFamily(name, bundleID)
        case .subsystem:
            return isSubsystem(name, bundleID)
                || candidate.labels.contains { isSubsystem($0, bundleID) }
        }
    }

    private func isFamily(_ name: String, _ bundleID: String) -> Bool {
        name == bundleID
            || name == "group." + bundleID
            || name.hasSuffix("." + bundleID)
    }

    private func isSubsystem(_ name: String, _ bundleID: String) -> Bool {
        name == bundleID || name.hasPrefix(bundleID + ".") || isFamily(name, bundleID)
    }

    // MARK: - Measurement

    private func measure(
        _ url: URL,
        bundleID: String?,
        rule: Rule,
        registry: InodeRegistry,
        warnings: inout [ScanWarning]
    ) -> ScanItem? {
        guard let measurement = calculator.measure(url, registry: registry) else {
            warnings.append(ScanWarning(
                ruleID: rule.id, path: url.path, code: .permissionDenied))
            return nil
        }
        // Look at everything the uninstaller may see; the plan decides deletability.
        guard case .allowed = policy.verdict(
            for: url, rule: rule, newestMTime: measurement.newestMTime,
            now: now, mode: .reportOnly) else { return nil }

        return ScanItem(
            ruleID: rule.id,
            url: url,
            isDirectory: measurement.isDirectory,
            allocatedBytes: measurement.allocatedBytes,
            fileCount: measurement.fileCount,
            newestMTime: measurement.newestMTime,
            identity: measurement.identity,
            bundleIdentifier: bundleID)
    }

    // MARK: - File system

    private func children(of directory: URL) -> [URL] {
        let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [])
        return (contents ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFDIR)
    }
}
