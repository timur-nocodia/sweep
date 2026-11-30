import Foundation

/// Rule category — corresponds to a group in the sidebar.
public enum Category: String, Codable, Sendable, CaseIterable {
    case applications
    case system
    case developer
    case files
    case downloads
    case privacy
    case trash
}

/// Deletion risk: `safe` can be selected by default, `caution` cannot.
public enum Risk: String, Codable, Sendable, CaseIterable {
    case safe
    case caution
}

/// Rule kind: glob traversal, Trash cleanup, or bundle discovery.
public enum RuleKind: String, Codable, Sendable {
    case glob
    case trash
    case largeFiles
    /// Uninstaller: `.app` + leftovers found via `CFBundleIdentifier`.
    case bundle
    /// Browser history/cookies: `permanent` only, blocked while the browser is running.
    case privacy
    /// Synthetic rule for paths explicitly selected by the user (Disk/Dev).
    /// Never present in the JSON catalog; freshness is not checked, roots are exact.
    case spaceCleanup

    /// Whether the item's freshness is checked (5 minutes). `trash`, `bundle`, and `privacy`
    /// are protected differently: Trash is already deleted, bundle/privacy by explicit choice.
    public var checksFreshness: Bool {
        self == .glob || self == .largeFiles
    }
}

/// Deletion mode: move to Trash or delete permanently.
public enum DeletionMode: String, Codable, Sendable {
    case trash
    case permanent
}

/// A single cleanup rule. One catalog file describes one rule.
public struct Rule: Codable, Sendable, Equatable, Identifiable {
    public let schema: Int
    public let id: String
    public let title: String
    public let localizedTitles: [String: String]?
    public let category: Category
    public let risk: Risk
    public let kind: RuleKind
    /// Empty for `kind == .trash`.
    public let roots: [String]
    public let exclude: [String]
    public let minAgeDays: Int
    public let minSizeBytes: Int64
    public let deletion: DeletionMode
    /// Only for `largeFiles`: maximum number of items in the output.
    public let limit: Int?
    /// Only for `privacy`: bundle IDs of browsers whose running state blocks the rule.
    public let browsers: [String]?

    public init(
        schema: Int = 1,
        id: String,
        title: String,
        localizedTitles: [String: String]? = nil,
        category: Category,
        risk: Risk,
        kind: RuleKind,
        roots: [String] = [],
        exclude: [String] = [],
        minAgeDays: Int = 0,
        minSizeBytes: Int64 = 0,
        deletion: DeletionMode,
        limit: Int? = nil,
        browsers: [String]? = nil
    ) {
        self.schema = schema
        self.id = id
        self.title = title
        self.localizedTitles = localizedTitles
        self.category = category
        self.risk = risk
        self.kind = kind
        self.roots = roots
        self.exclude = exclude
        self.minAgeDays = minAgeDays
        self.minSizeBytes = minSizeBytes
        self.deletion = deletion
        self.limit = limit
        self.browsers = browsers
    }

    /// Title for the requested locale with a fallback to `title`.
    public func title(for locale: String) -> String {
        localizedTitles?[locale] ?? title
    }
}
