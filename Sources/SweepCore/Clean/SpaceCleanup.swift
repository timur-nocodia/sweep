import Foundation

/// Opaque token: created only by DevScanner after verifying the worktree marker.
/// The UI cannot forge it because init is internal.
public struct RecognizedWorktree: Sendable, Equatable {
    public let root: URL

    init(root: URL) {
        self.root = root
    }
}

/// What exactly the user selected; additional prohibitions depend on it.
public enum SpaceDeletionContext: Sendable, Equatable {
    case explorerFile
    case containerCache
    case worktree(RecognizedWorktree)
}

public enum SpaceCleanWarning: String, Sendable, Equatable, Hashable {
    case containerCache
    case worktreeDirty
    case worktreeUnmerged
    case worktreeDetached
    case worktreeActive
}

public enum SpaceDenialReason: String, Sendable, Equatable {
    case outsideHome
    case trashRoot
    case vcsMetadata
    case credentials
    case appData
    case runtimeData
    case package
    case denyList
    case protectedData
    case symlink
    case bundleAncestor
    case immutable
    case policyDenied
    case notFound
    case notWorktree
}

/// An item the user explicitly selected in Disk/Dev.
public struct SpaceCleanItem: Identifiable, Sendable, Equatable {
    public var id: String { url.path }

    public let url: URL
    public let isDirectory: Bool
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let newestMTime: Date
    public let identity: ItemIdentity
    public let context: SpaceDeletionContext
    public let warnings: Set<SpaceCleanWarning>

    public init(
        url: URL,
        isDirectory: Bool,
        allocatedBytes: Int64,
        fileCount: Int,
        newestMTime: Date,
        identity: ItemIdentity,
        context: SpaceDeletionContext,
        warnings: Set<SpaceCleanWarning> = []
    ) {
        self.url = url
        self.isDirectory = isDirectory
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.newestMTime = newestMTime
        self.identity = identity
        self.context = context
        self.warnings = warnings
    }

    public func scanItem(ruleID: String) -> ScanItem {
        ScanItem(
            ruleID: ruleID,
            url: url,
            isDirectory: isDirectory,
            allocatedBytes: allocatedBytes,
            fileCount: fileCount,
            newestMTime: newestMTime,
            identity: identity)
    }
}

/// A PathPolicy-independent preflight for manual deletion.
/// The policy is still checked as a second layer.
public struct SpaceDeletionGuard: Sendable {
    private let home: URL
    private let deny: [String]
    private let protectedPaths: [String]
    private let trashRoot: String

    public init(
        home: URL,
        deny: [String],
        protectedPaths: [String],
        trashRoot: URL
    ) {
        self.home = PathUtils.canonical(home)
        self.deny = deny.map { PathUtils.normalize($0) }
        self.protectedPaths = protectedPaths.map { PathUtils.normalize($0) }
        self.trashRoot = PathUtils.normalize(trashRoot.path)
    }

    public func check(_ url: URL, context: SpaceDeletionContext) -> SpaceDenialReason? {
        let path = PathUtils.normalize(url.path)
        let homePath = PathUtils.normalize(home.path)
        guard PathUtils.isInside(path, homePath) else { return .outsideHome }
        guard !PathUtils.isInside(path, trashRoot) else { return .trashRoot }
        guard !deny.contains(where: { PathUtils.isInside(path, $0) }) else { return .denyList }
        guard !protectedPaths.contains(where: { PathUtils.isInside(path, $0) }) else {
            return .protectedData
        }
        guard !hasSymlinkComponent(path, home: homePath) else { return .symlink }
        guard !hasBundleAncestor(path) else { return .bundleAncestor }
        guard !hasImmutableFlag(path) else { return .immutable }

        switch context {
        case .explorerFile:
            if let reason = explorerReason(path, home: homePath) { return reason }
        case .containerCache:
            guard isContainerCache(path) else { return .appData }
        case .worktree(let token):
            guard PathUtils.normalize(token.root.path) == path else { return .notWorktree }
            guard WorktreeMarker.validate(root: token.root) else { return .notWorktree }
        }
        return nil
    }

    // MARK: - Explorer

    private func explorerReason(_ path: String, home: String) -> SpaceDenialReason? {
        let relative = relativeComponents(path, home: home)
        guard let first = relative.first else { return .outsideHome }

        if relative.contains(where: { [".git", ".hg", ".svn"].contains($0) }) {
            return .vcsMetadata
        }
        if relative.contains(where: { $0 == ".ssh" || $0 == ".gnupg" || $0 == ".aws" }) {
            return .credentials
        }
        if relative.starts(with: [".config", "gh"]) || relative == [".netrc"] {
            return .credentials
        }
        if relative.starts(with: [".docker"]) { return .runtimeData }
        if relative.starts(with: [".colima"]) || relative.starts(with: [".lima"]) {
            return .runtimeData
        }
        if relative.starts(with: [".orbstack"]) { return .runtimeData }
        if relative.starts(with: [".local", "share", "containers"]) {
            return .runtimeData
        }
        if relative.starts(with: ["Library", "Application Support"])
            || relative.starts(with: ["Library", "Preferences"])
            || relative.starts(with: ["Library", "Mail"])
            || relative.starts(with: ["Library", "Messages"])
            || relative.starts(with: ["Library", "Safari"]) {
            return .appData
        }
        if relative.starts(with: ["Library", "Group Containers", "group.com.docker"]) {
            return .appData
        }
        if relative.starts(with: ["Library", "Containers"]) {
            return isContainerCache(path) ? nil : .appData
        }
        if relative.starts(with: ["Library", "Group Containers"]) {
            return isGroupContainerCache(path) ? nil : .appData
        }
        if hasPackageExtension(path) { return .package }
        if hasPackageAncestor(path, home: home) { return .package }
        return nil
    }

    private func isContainerCache(_ path: String) -> Bool {
        let parts = PathUtils.normalize(path).split(separator: "/").map(String.init)
        guard let containers = parts.lastIndex(of: "Containers"),
              containers >= 1, parts[containers - 1] == "Library",
              parts.count > containers + 4 else { return false }
        return !parts[containers + 1].isEmpty
            && parts[containers + 2] == "Data"
            && parts[containers + 3] == "Library"
            && parts[containers + 4] == "Caches"
    }

    private func isGroupContainerCache(_ path: String) -> Bool {
        let parts = PathUtils.normalize(path).split(separator: "/").map(String.init)
        guard let group = parts.lastIndex(of: "Group Containers"),
              group >= 1, parts[group - 1] == "Library",
              parts.count > group + 4 else { return false }
        return !parts[group + 1].isEmpty
            && parts[group + 2] == "Library"
            && parts[group + 3] == "Caches"
    }

    private func hasPackageExtension(_ path: String) -> Bool {
        let extensionName = (path as NSString).pathExtension.lowercased()
        let packages: Set<String> = [
            "photoslibrary", "fcpbundle", "logicx", "band", "imovielibrary",
            "tvlibrary", "aplibrary", "lrlibrary", "sparsebundle", "sparseimage",
            "xcodeproj", "xcworkspace", "playground", "rtfd", "musiclibrary",
        ]
        return packages.contains(extensionName)
    }

    private func hasPackageAncestor(_ path: String, home: String) -> Bool {
        let relative = relativeComponents(path, home: home)
        guard !relative.isEmpty else { return false }
        var current = home
        for component in relative.dropLast() {
            current += "/" + component
            let url = URL(fileURLWithPath: current)
            if (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                return true
            }
        }
        return false
    }

    // MARK: - Helpers

    private func relativeComponents(_ path: String, home: String) -> [String] {
        guard PathUtils.isInside(path, home) else { return [] }
        let suffix = String(path.dropFirst(home.count))
        return suffix.split(separator: "/").map(String.init)
    }

    private func hasSymlinkComponent(_ path: String, home: String) -> Bool {
        var current = home
        for component in relativeComponents(path, home: home) {
            current += "/" + component
            var info = stat()
            if lstat(current, &info) != 0 { return false }
            if (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFLNK) { return true }
        }
        return false
    }

    private func hasBundleAncestor(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        guard components.count > 1 else { return false }
        var current = ""
        for component in components.dropLast() {
            current += "/" + component
            let isBundle = component.hasSuffix(".app")
                || component.hasSuffix(".bundle")
                || component.hasSuffix(".framework")
            guard isBundle else { continue }
            if FileManager.default.fileExists(atPath: current + "/Contents/Info.plist") {
                return true
            }
        }
        return false
    }

    private func hasImmutableFlag(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE)) != 0
    }
}

public struct WorktreeInfo: Sendable, Equatable {
    public let root: URL
    public let gitdir: URL
    public let mainRepo: URL
    public let branch: String?
    public let branchRef: String?

    public var isDetached: Bool { branchRef == nil }
}

/// Validation of the linked worktree `.git` file. Used by the scanner and the guard.
public enum WorktreeMarker {
    public static func validate(root: URL) -> Bool {
        info(root: root) != nil
    }

    public static func info(root: URL) -> WorktreeInfo? {
        let marker = root.appendingPathComponent(".git")
        var info = stat()
        guard lstat(marker.path, &info) == 0,
              (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFREG) else { return nil }
        guard let text = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
        let line = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let prefix = "gitdir: "
        guard line.hasPrefix(prefix) else { return nil }
        let raw = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        let gitdir = raw.hasPrefix("/")
            ? URL(fileURLWithPath: raw)
            : root.appendingPathComponent(raw)
        let canonical = PathUtils.canonical(gitdir)
        // submodule: .git/modules/<name> must not count as a worktree.
        if canonical.path.contains("/.git/modules/") { return nil }
        let parts = canonical.path.split(separator: "/").map(String.init)
        guard let worktreesIndex = parts.lastIndex(of: "worktrees"),
              worktreesIndex + 1 < parts.count else { return nil }
        let mainParts = Array(parts.prefix(worktreesIndex))
        guard !mainParts.isEmpty else { return nil }
        let main = "/" + mainParts.joined(separator: "/")
        guard FileManager.default.fileExists(atPath: main) else { return nil }
        let head = canonical.appendingPathComponent("HEAD")
        guard FileManager.default.fileExists(atPath: head.path) else { return nil }
        guard let headText = try? String(contentsOf: head, encoding: .utf8) else { return nil }
        let headLine = headText.trimmingCharacters(in: .whitespacesAndNewlines)
        let refPrefix = "ref: "
        let branchRef = headLine.hasPrefix(refPrefix)
            ? String(headLine.dropFirst(refPrefix.count)) : nil
        let branch = branchRef.flatMap { ref -> String? in
            let prefix = "refs/heads/"
            guard ref.hasPrefix(prefix) else { return nil }
            return String(ref.dropFirst(prefix.count))
        }
        return WorktreeInfo(
            root: root,
            gitdir: canonical,
            mainRepo: URL(fileURLWithPath: main, isDirectory: true),
            branch: branch,
            branchRef: branchRef)
    }
}


private extension Array where Element == String {
    func starts(with prefix: [String]) -> Bool {
        guard count >= prefix.count else { return false }
        return Array(self.prefix(prefix.count)) == prefix
    }
}
