import Foundation

public enum GlobParseError: Error, Equatable, Sendable {
    case empty
    case notAbsolute(String)
    case unsupportedWildcard(String)
    case unsupportedCharacter(Character)
}

/// Path dialect: `*` matches one component, `**` matches any number of components,
/// everything else is a literal. `?`, `[...]`, `{...}`, and escaping are not supported.
///
/// All patterns and paths are absolute, with `~` already expanded.
public struct Glob: Sendable, Equatable {
    enum Segment: Equatable, Sendable {
        case text(String)
        case any
        case globstar
    }

    let segments: [Segment]

    public static func parse(_ pattern: String) throws -> Glob {
        guard !pattern.isEmpty else { throw GlobParseError.empty }
        guard pattern.hasPrefix("/") else { throw GlobParseError.notAbsolute(pattern) }

        var segments: [Segment] = []
        for raw in pattern.split(separator: "/", omittingEmptySubsequences: true) {
            let component = String(raw)
            if let bad = component.first(where: { "?[]{}\\".contains($0) }) {
                throw GlobParseError.unsupportedCharacter(bad)
            }
            switch component {
            case "**":
                segments.append(.globstar)
            case "*":
                segments.append(.any)
            default:
                guard !component.contains("*") else {
                    throw GlobParseError.unsupportedWildcard(component)
                }
                segments.append(.text(Glob.normalize(component)))
            }
        }
        return Glob(segments: segments)
    }

    /// NFC + lowercase: APFS is case-insensitive by default.
    static func normalize(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
    }

    public func matches(_ path: String) -> Bool {
        let components = path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { Glob.normalize(String($0)) }
        let pattern = segments
        let n = pattern.count
        let m = components.count

        var dp = Array(repeating: Array(repeating: false, count: m + 1), count: n + 1)
        dp[0][0] = true
        guard n > 0 else { return m == 0 }

        for i in 1...n {
            if case .globstar = pattern[i - 1] {
                dp[i][0] = dp[i - 1][0]
            }
            for j in 1...m {
                switch pattern[i - 1] {
                case .text(let literal):
                    dp[i][j] = dp[i - 1][j - 1] && literal == components[j - 1]
                case .any:
                    dp[i][j] = dp[i - 1][j - 1]
                case .globstar:
                    dp[i][j] = dp[i - 1][j] || dp[i][j - 1]
                }
            }
        }
        return dp[n][m]
    }

    /// Conservative: `true` only when it can be proven that this pattern's language
    /// is entirely contained in `other`'s language.
    public func subset(of other: Glob) -> Bool {
        subset(from: 0, of: 0, other.segments)
    }

    private func subset(from i: Int, of j: Int, _ other: [Segment]) -> Bool {
        let mine = segments
        if i == mine.count && j == other.count { return true }
        if j < other.count, case .globstar = other[j] {
            if subset(from: i, of: j + 1, other) { return true }
            return i < mine.count && subset(from: i + 1, of: j, other)
        }
        guard i < mine.count, j < other.count else { return false }

        switch (mine[i], other[j]) {
        case (.globstar, _):
            return false
        case (_, .globstar):
            // Already handled by the branch above; we only get here when it cannot be proven.
            return false
        case (.any, .any):
            return subset(from: i + 1, of: j + 1, other)
        case (.any, .text), (.text, .any):
            return subset(from: i + 1, of: j + 1, other)
        case (.text(let a), .text(let b)):
            return a == b && subset(from: i + 1, of: j + 1, other)
        }
    }

    /// Conservative: `true` when it cannot be proven — rejecting the rule is safer.
    public func intersects(_ other: Glob) -> Bool {
        intersects(from: 0, of: 0, other.segments)
    }

    private func intersects(from i: Int, of j: Int, _ other: [Segment]) -> Bool {
        let mine = segments
        if i == mine.count {
            return other[j...].allSatisfy { if case .globstar = $0 { return true } else { return false } }
        }
        if j == other.count {
            return mine[i...].allSatisfy { if case .globstar = $0 { return true } else { return false } }
        }

        switch (mine[i], other[j]) {
        case (.globstar, _):
            return intersects(from: i + 1, of: j, other) || intersects(from: i, of: j + 1, other)
        case (_, .globstar):
            return intersects(from: i, of: j + 1, other) || intersects(from: i + 1, of: j, other)
        case (.any, .any), (.any, .text), (.text, .any):
            return intersects(from: i + 1, of: j + 1, other)
        case (.text(let a), .text(let b)):
            return a == b && intersects(from: i + 1, of: j + 1, other)
        }
    }
}
