import Darwin
import Foundation

public enum PathVerdict: Equatable, Sendable {
    case allowed
    case denied(PathDenialReason)
}

public enum PathDenialReason: String, Codable, Sendable, Equatable {
    case outsideAllowlist
    case denylist
    case protectedData
    case symlinkInPath
    case bundleAncestor
    case immutableFlags
    case tooRecent
}

/// The single place that decides whether this path may be touched.
public struct PathPolicy: Sendable {
    public let home: URL
    public let allow: [AllowPattern]
    public let deny: [String]
    /// User roots: forbidden in `deletable`, shown in `reportOnly`.
    public let denyForDeletion: [String]
    public let protectedPaths: [String]
    public let trashRoot: URL
    public let freshnessWindow: TimeInterval
    /// Root of the "system" volume: injected for uninstaller tests.
    /// In the live app it is `/`; in a fixture, a temporary directory.
    public let systemRoot: URL

    public init(
        home: URL,
        allow: [AllowPattern],
        deny: [String],
        denyForDeletion: [String] = [],
        protectedPaths: [String],
        trashRoot: URL,
        freshnessWindow: TimeInterval = 300,
        systemRoot: URL = URL(fileURLWithPath: "/", isDirectory: true)
    ) {
        self.home = home
        self.allow = allow
        self.deny = deny
        self.denyForDeletion = denyForDeletion
        self.protectedPaths = protectedPaths
        self.trashRoot = trashRoot
        self.freshnessWindow = freshnessWindow
        self.systemRoot = systemRoot
    }

    /// Standard policy for the user's home: allowlist §9.2, denylist §9.3.
    public static func standard(
        home: URL,
        support: URL,
        systemRoot: URL = URL(fileURLWithPath: "/", isDirectory: true)
    ) throws -> PathPolicy {
        let home = PathUtils.canonical(home)
        let support = PathUtils.canonical(support)
        let systemRoot = PathUtils.canonical(systemRoot)
        let denyPaths = [
            "~/Library/Keychains",
            "~/Library/Mobile Documents",
            "~/Library/CloudStorage",
            "~/Library/Application Support/com.apple.sharedfilelist",
            "~/Library/Developer/CoreSimulator/Devices",
        ].map { PathUtils.expand($0, home: home) }
            + [
                "/System", "/usr", "/bin", "/sbin", "/etc",
                "/private/var/db", "/private/var/vm", "/Library/Apple",
            ]

        let denyForDeletion = ["~/Documents", "~/Desktop", "~/Pictures", "~/Music", "~/Movies"]
            .map { PathUtils.expand($0, home: home) }

        return PathPolicy(
            home: home,
            allow: try SweepDefaults.allow(home: home),
            deny: denyPaths,
            denyForDeletion: denyForDeletion,
            protectedPaths: [PathUtils.normalize(support.path)],
            trashRoot: home.appendingPathComponent(".Trash", isDirectory: true),
            systemRoot: systemRoot
        )
    }

    /// Where to look for `.app`: `~/Applications` and `/Applications`.
    public var applicationDirectories: [URL] {
        [
            home.appendingPathComponent("Applications", isDirectory: true),
            systemRoot.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    /// Leftovers in the user library.
    public var userLeftoverDirectories: [URL] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return [
            "Application Support", "Caches", "Preferences", "Containers",
            "Group Containers", "LaunchAgents",
        ].map { library.appendingPathComponent($0, isDirectory: true) }
    }

    /// System-level leftovers: shown only; deleting them without a helper is impossible.
    public var systemLeftoverDirectories: [URL] {
        let library = systemRoot.appendingPathComponent("Library", isDirectory: true)
        return ["LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools"]
            .map { library.appendingPathComponent($0, isDirectory: true) }
    }

    /// Rule root patterns: for `trash`, the direct children of Trash;
    /// for `bundle`, applications and known leftover locations.
    public func rootPatterns(for rule: Rule) -> [String] {
        switch rule.kind {
        case .trash:
            return [PathUtils.normalize(trashRoot.path) + "/*"]
        case .glob, .largeFiles, .privacy, .spaceCleanup:
            return rule.roots.map { PathUtils.expand($0, home: home) }
        case .bundle:
            let directories = applicationDirectories
                + userLeftoverDirectories
                + systemLeftoverDirectories
            return directories.map { PathUtils.normalize($0.path) + "/*" }
        }
    }

    /// `reportOnly` relaxes only the allowlist: denylist, symlinks, and bundles still apply.
    /// `explicitlyApproved` is used only for Large Files: the user
    /// explicitly selected the item, so report-only roots may be deleted. Denylist,
    /// protected data, symlinks, and bundles are still forbidden.
    public enum Mode: Sendable { case deletable, reportOnly, explicitlyApproved }

    public func verdict(
        for url: URL,
        rule: Rule,
        newestMTime: Date,
        now: Date,
        mode: Mode = .deletable
    ) -> PathVerdict {
        let path = PathUtils.expand(url.path, home: home)
        let insideHome = PathUtils.isInside(path, home.path)

        // The uninstaller sees `/Applications` and `/Library`, but only
        // user-owned items there may be deleted; the rest is report-only.
        if !insideHome {
            guard rule.kind == .bundle, allowsOutsideHomeBundlePath(path, mode: mode) else {
                return .denied(.outsideAllowlist)
            }
            if isSymlink(path) {
                return .denied(.symlinkInPath)
            }
        }
        if protectedPaths.contains(where: { PathUtils.isInside(path, $0) }) {
            return .denied(.protectedData)
        }
        if deny.contains(where: { PathUtils.isInside(path, $0) }) {
            return .denied(.denylist)
        }
        if mode == .deletable, denyForDeletion.contains(where: { PathUtils.isInside(path, $0) }) {
            return .denied(.denylist)
        }
        if hasSymlinkComponent(path) {
            return .denied(.symlinkInPath)
        }
        if hasBundleAncestor(path) {
            return .denied(.bundleAncestor)
        }
        if hasImmutableFlag(path) {
            return .denied(.immutableFlags)
        }
        // For a bundle, the exact set of locations from rootPatterns replaces the shared allowlist.
        // reportOnly and explicitlyApproved do not check the shared allowlist:
        // they are constrained by the specific rule's rootPatterns.
        if mode == .deletable, rule.kind != .bundle {
            guard allow.contains(where: { $0.contains(path) }) else {
                return .denied(.outsideAllowlist)
            }
        }
        let rootAllowed: Bool
        if rule.kind == .spaceCleanup {
            let exactRoots = rule.roots.map {
                PathUtils.normalize(PathUtils.expand($0, home: home))
            }
            rootAllowed = exactRoots.contains(PathUtils.normalize(path))
        } else {
            rootAllowed = rootPatterns(for: rule).contains(where: { matches($0, path) })
        }
        guard rootAllowed else {
            return .denied(.outsideAllowlist)
        }
        if rule.kind.checksFreshness,
           now.timeIntervalSince(newestMTime) < freshnessWindow {
            return .denied(.tooRecent)
        }
        return .allowed
    }

    /// A path outside `home` that the uninstaller may see/delete.
    private func allowsOutsideHomeBundlePath(_ path: String, mode: Mode) -> Bool {
        let applicationPatterns = applicationDirectories.map {
            PathUtils.normalize($0.path) + "/*"
        }
        if applicationPatterns.contains(where: { matches($0, path) }) {
            guard mode != .reportOnly else { return true }
            // A `.app` in `/Applications` is deleted without a helper only if the owner is the user.
            return ownerUID(path) == getuid()
        }
        guard mode == .reportOnly else { return false }
        let systemPatterns = systemLeftoverDirectories.map {
            PathUtils.normalize($0.path) + "/*"
        }
        return systemPatterns.contains(where: { matches($0, path) })
    }

    public func identity(of url: URL) -> ItemIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return ItemIdentity(
            device: UInt64(info.st_dev),
            inode: UInt64(info.st_ino),
            mode: UInt32(info.st_mode)
        )
    }

    // MARK: - Internals

    private func matches(_ pattern: String, _ path: String) -> Bool {
        (try? Glob.parse(pattern))?.matches(path) ?? false
    }

    /// Symlinks are checked from `home` down to the leaf: paths above home are not ours.
    private func hasSymlinkComponent(_ path: String) -> Bool {
        let homePath = PathUtils.normalize(home.path)
        guard path.hasPrefix(homePath) else { return false }
        let relative = path.dropFirst(homePath.count).split(separator: "/").map(String.init)

        var current = homePath
        for component in relative {
            current += "/" + component
            var info = stat()
            if lstat(current, &info) != 0 { return false }
            if (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFLNK) { return true }
        }
        return false
    }

    /// A bundle is identified by its real marker, not by a name suffix:
    /// otherwise `com.other.app` in Containers is falsely treated as an app.
    private func hasBundleAncestor(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        guard components.count > 1 else { return false }

        var current = ""
        for component in components.dropLast() {
            current += "/" + component
            let isBundleName = component.hasSuffix(".app")
                || component.hasSuffix(".bundle")
                || component.hasSuffix(".framework")
            guard isBundleName else { continue }
            if FileManager.default.fileExists(atPath: current + "/Contents/Info.plist") {
                return true
            }
        }
        return false
    }

    private func hasImmutableFlag(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_flags & UInt32(UF_IMMUTABLE)) != 0
            || (info.st_flags & UInt32(SF_IMMUTABLE)) != 0
    }

    private func isSymlink(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFLNK)
    }

    private func ownerUID(_ path: String) -> uid_t? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return info.st_uid
    }
}
