import Foundation

public enum RuleCatalogError: Error, Equatable, Sendable, CustomStringConvertible {
    case unreadable(URL, String)
    case unsupportedSchema(URL, Int)
    case invalidField(URL, field: String, reason: String)
    case filenameMismatch(URL, id: String)
    case rootOutsideAllowlist(String, id: String)
    case overlappingRules(String, String, String)

    public var description: String {
        switch self {
        case .unreadable(let url, let reason):
            return "cannot read \(url.path): \(reason)"
        case .unsupportedSchema(let url, let version):
            return "\(url.lastPathComponent): unsupported schema \(version)"
        case .invalidField(let url, let field, let reason):
            return "\(url.lastPathComponent): field \(field) — \(reason)"
        case .filenameMismatch(let url, let id):
            return "\(url.lastPathComponent): id \(id) does not match the filename"
        case .rootOutsideAllowlist(let root, let id):
            return "rule \(id): root \(root) is outside the allowlist"
        case .overlappingRules(let a, let b, let path):
            return "rules \(a) and \(b) overlap: \(path)"
        }
    }
}

public struct RuleCatalog {
    /// Loads the bundled catalog, overlays the user catalog (by `id`), and validates the result.
    public static func load(
        bundled: URL,
        user: URL?,
        home: URL,
        allow: [AllowPattern]
    ) throws -> [Rule] {
        var merged: [String: Rule] = [:]
        var sources: [String: URL] = [:]

        for url in try jsonFiles(in: bundled) {
            let rule = try decode(url)
            try validate(rule, at: url, home: home, allow: allow)
            merged[rule.id] = rule
            sources[rule.id] = url
        }

        if let user, FileManager.default.fileExists(atPath: user.path) {
            for url in try jsonFiles(in: user) {
                let rule = try decode(url)
                try validate(rule, at: url, home: home, allow: allow)
                merged[rule.id] = rule
                sources[rule.id] = url
            }
        }

        let rules = merged.values.sorted { $0.id < $1.id }
        try validateNoOverlaps(rules, home: home)
        return rules
    }

    // MARK: - Loading

    private static func jsonFiles(in directory: URL) throws -> [URL] {
        do {
            return try FileManager.default
                .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            throw RuleCatalogError.unreadable(directory, error.localizedDescription)
        }
    }

    private static func decode(_ url: URL) throws -> Rule {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw RuleCatalogError.unreadable(url, error.localizedDescription)
        }
        do {
            return try JSONDecoder().decode(Rule.self, from: data)
        } catch {
            throw RuleCatalogError.invalidField(url, field: "json", reason: error.localizedDescription)
        }
    }

    // MARK: - Single-rule validation

    private static func validate(_ rule: Rule, at url: URL, home: URL, allow: [AllowPattern]) throws {
        guard rule.schema == 1 else {
            throw RuleCatalogError.unsupportedSchema(url, rule.schema)
        }
        guard isValidID(rule.id) else {
            throw RuleCatalogError.invalidField(url, field: "id", reason: "expected [a-z0-9-]+")
        }
        guard url.deletingPathExtension().lastPathComponent == rule.id else {
            throw RuleCatalogError.filenameMismatch(url, id: rule.id)
        }
        guard rule.title.isEmpty == false else {
            throw RuleCatalogError.invalidField(url, field: "title", reason: "empty")
        }
        guard rule.minAgeDays >= 0 else {
            throw RuleCatalogError.invalidField(url, field: "minAgeDays", reason: "negative")
        }
        guard rule.minSizeBytes >= 0 else {
            throw RuleCatalogError.invalidField(url, field: "minSizeBytes", reason: "negative")
        }
        if rule.kind != .privacy, let browsers = rule.browsers, !browsers.isEmpty {
            throw RuleCatalogError.invalidField(
                url, field: "browsers", reason: "only allowed for privacy")
        }

        switch rule.kind {
        case .glob:
            guard rule.deletion == .trash else {
                throw RuleCatalogError.invalidField(
                    url, field: "deletion", reason: "a glob rule can only move items to Trash")
            }
            guard !rule.roots.isEmpty else {
                throw RuleCatalogError.invalidField(url, field: "roots", reason: "empty")
            }
            for root in rule.roots {
                let expanded = PathUtils.expand(root, home: home)
                let prefix = PathUtils.literalPrefix(expanded)
                guard PathUtils.isInside(prefix, home.path) else {
                    throw RuleCatalogError.invalidField(
                        url, field: "roots", reason: "root \(expanded) is outside home")
                }
                let glob = try parseGlob(expanded, url: url, field: "roots")
                guard allow.contains(where: { $0.contains(glob: glob) }) else {
                    throw RuleCatalogError.rootOutsideAllowlist(expanded, id: rule.id)
                }
            }
        case .largeFiles:
            guard rule.deletion == .trash else {
                throw RuleCatalogError.invalidField(
                    url, field: "deletion", reason: "largeFiles can only move items to Trash")
            }
            guard !rule.roots.isEmpty else {
                throw RuleCatalogError.invalidField(url, field: "roots", reason: "empty")
            }
            for root in rule.roots {
                let expanded = PathUtils.expand(root, home: home)
                let prefix = PathUtils.literalPrefix(expanded)
                guard PathUtils.isInside(prefix, home.path) else {
                    throw RuleCatalogError.invalidField(
                        url, field: "roots", reason: "root \(expanded) is outside home")
                }
                _ = try parseGlob(expanded, url: url, field: "roots")
            }
            if let limit = rule.limit, limit <= 0 {
                throw RuleCatalogError.invalidField(url, field: "limit", reason: "must be > 0")
            }

        case .privacy:
            guard rule.deletion == .permanent else {
                throw RuleCatalogError.invalidField(
                    url, field: "deletion", reason: "privacy can only delete permanently")
            }
            guard !rule.roots.isEmpty else {
                throw RuleCatalogError.invalidField(url, field: "roots", reason: "empty")
            }
            for root in rule.roots {
                let expanded = PathUtils.expand(root, home: home)
                let prefix = PathUtils.literalPrefix(expanded)
                guard PathUtils.isInside(prefix, home.path) else {
                    throw RuleCatalogError.invalidField(
                        url, field: "roots", reason: "root \(expanded) is outside home")
                }
                let glob = try parseGlob(expanded, url: url, field: "roots")
                guard allow.contains(where: { $0.contains(glob: glob) }) else {
                    throw RuleCatalogError.rootOutsideAllowlist(expanded, id: rule.id)
                }
            }
            guard let browsers = rule.browsers, !browsers.isEmpty else {
                throw RuleCatalogError.invalidField(
                    url, field: "browsers", reason: "at least one bundle id is required")
            }
            guard browsers.allSatisfy({ !$0.isEmpty }) else {
                throw RuleCatalogError.invalidField(
                    url, field: "browsers", reason: "empty bundle id")
            }

        case .bundle:
            guard rule.roots.isEmpty else {
                throw RuleCatalogError.invalidField(
                    url, field: "roots", reason: "a bundle rule cannot have roots")
            }
            guard rule.deletion == .trash else {
                throw RuleCatalogError.invalidField(
                    url, field: "deletion", reason: "a bundle rule can only move items to Trash")
            }

        case .trash:
            guard rule.roots.isEmpty else {
                throw RuleCatalogError.invalidField(
                    url, field: "roots", reason: "a trash rule cannot have roots")
            }
            guard rule.deletion == .permanent else {
                throw RuleCatalogError.invalidField(
                    url, field: "deletion", reason: "a trash rule can only delete permanently")
            }

        case .spaceCleanup:
            // Synthetic-only: never loaded from the JSON catalog.
            throw RuleCatalogError.invalidField(
                url, field: "kind", reason: "spaceCleanup cannot be set in JSON")
        }

        for exclude in rule.exclude {
            let expanded = PathUtils.expand(exclude, home: home)
            _ = try parseGlob(expanded, url: url, field: "exclude")
        }
    }

    private static func parseGlob(_ pattern: String, url: URL, field: String) throws -> Glob {
        do {
            return try Glob.parse(pattern)
        } catch {
            throw RuleCatalogError.invalidField(url, field: field, reason: String(describing: error))
        }
    }

    private static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        return id.allSatisfy { character in
            character == "-" || (character.isASCII && (character.isLowercase || character.isNumber))
        }
    }

    // MARK: - Overlaps

    private static func validateNoOverlaps(_ rules: [Rule], home: URL) throws {
        let globRules = rules.filter { $0.kind == .glob }
        for (index, left) in globRules.enumerated() {
            for right in globRules[(index + 1)...] {
                try validateNoOverlap(left, right, home: home)
            }
        }
    }

    private static func validateNoOverlap(_ left: Rule, _ right: Rule, home: URL) throws {
        for leftRoot in left.roots {
            for rightRoot in right.roots {
                let leftPath = PathUtils.expand(leftRoot, home: home)
                let rightPath = PathUtils.expand(rightRoot, home: home)
                guard let leftGlob = try? Glob.parse(leftPath),
                      let rightGlob = try? Glob.parse(rightPath) else { continue }

                if leftGlob.intersects(rightGlob) {
                    throw RuleCatalogError.overlappingRules(left.id, right.id, leftPath)
                }
                let leftNested = (try? Glob.parse(rightPath + "/**")).map { leftGlob.subset(of: $0) } ?? false
                let rightNested = (try? Glob.parse(leftPath + "/**")).map { rightGlob.subset(of: $0) } ?? false
                if leftNested || rightNested {
                    throw RuleCatalogError.overlappingRules(left.id, right.id, leftPath)
                }
            }
        }
    }
}
