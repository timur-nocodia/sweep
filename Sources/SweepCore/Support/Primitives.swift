import Foundation

/// Allowed path pattern: a glob recorded as absolute (with `~` expanded).
public struct AllowPattern: Sendable, Equatable {
    public let pattern: String
    let glob: Glob

    public init(_ raw: String, home: URL) throws {
        let expanded = PathUtils.expand(raw, home: home)
        self.pattern = expanded
        self.glob = try Glob.parse(expanded)
    }

    public func contains(_ absolutePath: String) -> Bool {
        glob.matches(absolutePath)
    }

    func contains(glob other: Glob) -> Bool {
        other.subset(of: glob)
    }
}

import Darwin

public enum PathUtils {
    /// Resolves symlinks in an existing path (`/var` → `/private/var`).
    public static func canonical(_ url: URL) -> URL {
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        // The path does not exist yet (e.g. a future Trash) — canonicalize the parent.
        let parent = url.deletingLastPathComponent()
        guard parent.path != url.path, let resolvedParent = realpath(parent.path, nil) else {
            return url
        }
        defer { free(resolvedParent) }
        return URL(fileURLWithPath: String(cString: resolvedParent), isDirectory: true)
            .appendingPathComponent(url.lastPathComponent)
    }

    /// Expands `~` and normalizes the path: `..`, `//`, trailing `/`.
    public static func expand(_ path: String, home: URL) -> String {
        if path == "~" { return normalize(home.path) }
        if path.hasPrefix("~/") {
            return normalize(home.path + String(path.dropFirst()))
        }
        return normalize(path)
    }

    public static func normalize(_ path: String) -> String {
        var parts: [String] = []
        for component in path.split(separator: "/") {
            switch component {
            case ".":
                continue
            case "..":
                if !parts.isEmpty { parts.removeLast() }
            default:
                parts.append(String(component))
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Literal part of the pattern up to the first glob segment.
    public static func literalPrefix(_ pattern: String) -> String {
        var parts: [String] = []
        for component in pattern.split(separator: "/") {
            if component.contains("*") { break }
            parts.append(String(component))
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func isInside(_ path: String, _ root: String) -> Bool {
        if path == root { return true }
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

public enum SweepDefaults {
    /// Global allowlist from spec §9.2.
    public static let allowPatterns: [String] = [
        "~/Library/Caches/**",
        "~/Library/Logs/**",
        "~/Library/Developer/Xcode/DerivedData/**",
        "~/Library/Developer/Xcode/Archives/**",
        "~/Library/Developer/Xcode/iOS DeviceSupport/**",
        "~/Library/Developer/CoreSimulator/Caches/**",
        "~/Library/Application Support/MobileSync/Backup/**",
        "~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/**",
        "~/Library/Mail/**/MailData/Attachments/**",
        "~/Library/Containers/com.apple.Photos/Data/Library/Caches/**",
        "~/Library/Application Support/*/Caches/**",
        // Privacy: browser history and cookies.
        "~/Library/Safari/**",
        "~/Library/Cookies/**",
        "~/Library/Containers/com.apple.Safari/**",
        "~/Library/Application Support/Google/Chrome/**",
        "~/Library/Application Support/Firefox/**",
        "~/Library/Application Support/Code/**",
        "~/Library/Application Support/Code - Insiders/**",
        "~/Library/Application Support/Cursor/**",
        "~/Library/Application Support/VSCodium/**",
        // Developer tool caches (Xcode paths are added by separate rules).
        "~/.npm/**",
        "~/.cargo/**",
        "~/.gradle/**",
        "~/.ivy2/**",
        "~/.pub-cache/**",
        "~/.nuget/**",
        "~/.yarn/**",
        "~/.bun/**",
        "~/.cache/pip/**",
        "~/.cache/uv/**",
        "~/.cache/pre-commit/**",
        "~/.cache/bazel/**",
        "~/.cache/bazelisk/**",
        "~/.cache/deno/**",
        "~/.cache/coursier/**",
        "~/.terraform.d/**",
        "~/.kube/**",
        "~/.android/**",
        "~/go/pkg/mod/cache/**",
        "~/Library/pnpm/**",
        "~/.local/share/pnpm/**",
        "~/Downloads/*",
        "~/.Trash/*",
    ]

    public static func allow(home: URL) throws -> [AllowPattern] {
        try allowPatterns.map { try AllowPattern($0, home: home) }
    }
}

public struct AppPaths: Sendable {
    public let home: URL
    public let support: URL

    public init(home: URL, support: URL) {
        self.home = home
        self.support = support
    }

    public var journal: URL { support.appendingPathComponent("Journal/journal.jsonl") }
    public var userRules: URL { support.appendingPathComponent("Rules") }
    /// Last scan: restored on the next launch.
    public var scanCache: URL { support.appendingPathComponent("Scan/scan.json") }

    public static func live() -> AppPaths {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        return AppPaths(
            home: home,
            support: home.appendingPathComponent("Library/Application Support/Sweep", isDirectory: true)
        )
    }

    public static func fixture(home: URL) -> AppPaths {
        AppPaths(
            home: home,
            support: home.appendingPathComponent("Library/Application Support/Sweep", isDirectory: true)
        )
    }
}

public enum SweepResources {
    /// Built-in rule catalog v1 inside the package resources.
    public static var rulesV1: URL? {
        Bundle.module.resourceURL?.appendingPathComponent("Rules/v1", isDirectory: true)
    }
}
