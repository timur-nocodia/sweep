import Foundation
import Testing
@testable import SweepCore

/// Temporary "home" directory with a fixture rule catalog.
struct CatalogFixture {
    let home: URL
    let rules: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepTests-\(UUID().uuidString)", isDirectory: true)
        home = base.appendingPathComponent("home", isDirectory: true)
        rules = base.appendingPathComponent("rules", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: home.deletingLastPathComponent())
    }

    func write(_ name: String, _ json: String) throws {
        try Data(json.utf8).write(to: rules.appendingPathComponent("\(name).json"))
    }

    func allow() throws -> [AllowPattern] {
        try SweepDefaults.allow(home: home)
    }

    func load(user: URL? = nil) throws -> [Rule] {
        try RuleCatalog.load(bundled: rules, user: user, home: home, allow: try allow())
    }
}

private func ruleJSON(
    id: String,
    schema: Int = 1,
    kind: String = "glob",
    deletion: String = "trash",
    roots: [String] = ["~/Library/Caches/*"],
    category: String = "system",
    risk: String = "safe",
    browsers: [String]? = nil
) -> String {
    let browsersField = browsers.map {
        ",\n  \"browsers\": [\($0.map { "\"\($0)\"" }.joined(separator: ", "))]"
    } ?? ""
    return """
    {
      "schema": \(schema),
      "id": "\(id)",
      "title": "Title",
      "category": "\(category)",
      "risk": "\(risk)",
      "kind": "\(kind)",
      "roots": [\(roots.map { "\"\($0)\"" }.joined(separator: ", "))],
      "exclude": [],
      "minAgeDays": 0,
      "minSizeBytes": 0,
      "deletion": "\(deletion)"\(browsersField)
    }
    """
}

@Suite("Catalog: bundled rules")
struct BundledCatalogTests {
    @Test("bundled rules are valid and sorted")
    func bundledRulesAreValid() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }

        let bundled = try #require(SweepResources.rulesV1)
        let rules = try RuleCatalog.load(
            bundled: bundled, user: nil, home: fixture.home, allow: try fixture.allow())

        #expect(rules.map(\.id) == [
            "app-support-caches", "chrome-privacy", "dev-caches", "firefox-privacy",
            "ios-backups", "large-files", "mail-attachments", "old-downloads",
            "photos-caches", "safari-privacy", "simulator-caches", "trash",
            "uninstaller", "user-caches", "user-logs", "xcode-archives",
            "xcode-derived-data", "xcode-device-support",
        ])
        #expect(rules.filter { $0.category == .developer }.count == 5)
        #expect(rules.first { $0.id == "old-downloads" }?.minAgeDays == 30)
        #expect(rules.first { $0.id == "old-downloads" }?.risk == .caution)
        #expect(rules.first { $0.id == "trash" }?.deletion == .permanent)
        #expect(rules.first { $0.id == "trash" }?.kind == .trash)
        #expect(rules.first { $0.id == "uninstaller" }?.kind == .bundle)
        #expect(rules.first { $0.id == "uninstaller" }?.category == .applications)
        #expect(rules.first { $0.id == "safari-privacy" }?.deletion == .permanent)
        #expect(rules.first { $0.id == "safari-privacy" }?.browsers == ["com.apple.Safari"])
        #expect(rules.filter { $0.category == .privacy }.count == 3)
        #expect(rules.first { $0.id == "user-caches" }?.title(for: "ru") == "Кэши приложений")
        #expect(rules.allSatisfy { $0.localizedTitles?["ru"]?.isEmpty == false })
    }
}

@Suite("Catalog: validation errors")
struct CatalogValidationTests {
    @Test("file name must match id")
    func filenameMismatch() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("wrong-name", ruleJSON(id: "user-caches"))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("unknown schema is rejected")
    func unsupportedSchema() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("user-caches", ruleJSON(id: "user-caches", schema: 2))

        var caught: RuleCatalogError?
        do { _ = try fixture.load() } catch let error as RuleCatalogError { caught = error }
        guard case .unsupportedSchema(_, 2) = caught else {
            Issue.record("expected unsupportedSchema, got \(String(describing: caught))")
            return
        }
    }

    @Test("invalid id is rejected")
    func invalidID() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("User_Caches", ruleJSON(id: "User_Caches"))

        var caught: RuleCatalogError?
        do { _ = try fixture.load() } catch let error as RuleCatalogError { caught = error }
        guard case .invalidField(_, "id", _) = caught else {
            Issue.record("expected invalidField(id), got \(String(describing: caught))")
            return
        }
    }

    @Test("bundle rule cannot have roots")
    func bundleWithRoots() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "uninstaller",
            ruleJSON(id: "uninstaller", kind: "bundle", roots: ["~/Applications/*"],
                     category: "applications", risk: "caution"))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("bundle rule cannot delete permanently")
    func bundlePermanent() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "uninstaller",
            ruleJSON(id: "uninstaller", kind: "bundle", deletion: "permanent", roots: [],
                     category: "applications", risk: "caution"))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("privacy rule cannot delete to Trash")
    func privacyTrash() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "safari-privacy",
            ruleJSON(id: "safari-privacy", kind: "privacy", deletion: "trash",
                     roots: ["~/Library/Safari/History.db"], category: "privacy",
                     risk: "caution", browsers: ["com.apple.Safari"]))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("privacy rule without browsers is rejected")
    func privacyWithoutBrowsers() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "safari-privacy",
            ruleJSON(id: "safari-privacy", kind: "privacy", deletion: "permanent",
                     roots: ["~/Library/Safari/History.db"], category: "privacy",
                     risk: "caution"))

        var caught: RuleCatalogError?
        do { _ = try fixture.load() } catch let error as RuleCatalogError { caught = error }
        guard case .invalidField(_, "browsers", _) = caught else {
            Issue.record("expected invalidField(browsers), got \(String(describing: caught))")
            return
        }
    }

    @Test("browsers on a regular rule are rejected")
    func browsersOnGlobRule() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "user-caches",
            ruleJSON(id: "user-caches", browsers: ["com.apple.Safari"]))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("trash rule cannot have roots")
    func trashWithRoots() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "trash",
            ruleJSON(id: "trash", kind: "trash", deletion: "permanent",
                     roots: ["~/Library/Caches/*"], category: "trash", risk: "caution"))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("glob rule cannot delete permanently")
    func globPermanent() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("user-caches", ruleJSON(id: "user-caches", deletion: "permanent"))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("root outside allowlist is rejected")
    func rootOutsideAllowlist() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("docs", ruleJSON(id: "docs", roots: ["~/Documents/*"]))

        var caught: RuleCatalogError?
        do { _ = try fixture.load() } catch let error as RuleCatalogError { caught = error }
        guard case .rootOutsideAllowlist = caught else {
            Issue.record("expected rootOutsideAllowlist, got \(String(describing: caught))")
            return
        }
    }

    @Test("overlapping rules are rejected")
    func overlappingRules() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("caches", ruleJSON(id: "caches", roots: ["~/Library/Caches/*"]))
        try fixture.write("caches-foo", ruleJSON(id: "caches-foo", roots: ["~/Library/Caches/Foo/*"]))

        var caught: RuleCatalogError?
        do { _ = try fixture.load() } catch let error as RuleCatalogError { caught = error }
        guard case .overlappingRules = caught else {
            Issue.record("expected overlappingRules, got \(String(describing: caught))")
            return
        }
    }

    @Test("a nested rule under a foreign root is rejected")
    func nestedRules() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("caches", ruleJSON(id: "caches", roots: ["~/Library/Caches/*"]))
        try fixture.write("nested", ruleJSON(id: "nested", roots: ["~/Library/Caches/Foo/Bar/*"]))

        #expect(throws: RuleCatalogError.self) { try fixture.load() }
    }

    @Test("a middle * passes validation")
    func middleWildcard() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "app-support-caches",
            ruleJSON(id: "app-support-caches",
                     roots: ["~/Library/Application Support/*/Caches/*"]))

        let rules = try fixture.load()
        #expect(rules.count == 1)
    }
}

@Suite("Catalog: user layer")
struct UserCatalogTests {
    @Test("a rule with the same id overrides the bundled one")
    func overrideByID() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("user-caches", ruleJSON(id: "user-caches"))

        let userDir = try fixture.home
            .appendingPathComponent("user-rules", isDirectory: true)
        try FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)
        let override = """
        {
          "schema": 1,
          "id": "user-caches",
          "title": "Overridden",
          "category": "system",
          "risk": "caution",
          "kind": "glob",
          "roots": ["~/Library/Caches/*"],
          "exclude": [],
          "minAgeDays": 0,
          "minSizeBytes": 0,
          "deletion": "trash"
        }
        """
        try Data(override.utf8).write(to: userDir.appendingPathComponent("user-caches.json"))

        let rules = try fixture.load(user: userDir)
        #expect(rules.count == 1)
        #expect(rules[0].title == "Overridden")
        #expect(rules[0].risk == .caution)
    }

    @Test("a new id from the user layer is added")
    func addNewRule() throws {
        let fixture = try CatalogFixture()
        defer { fixture.cleanup() }
        try fixture.write("user-caches", ruleJSON(id: "user-caches"))

        let userDir = try fixture.home
            .appendingPathComponent("user-rules", isDirectory: true)
        try FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)
        try Data(ruleJSON(id: "user-logs", roots: ["~/Library/Logs/*"]).utf8)
            .write(to: userDir.appendingPathComponent("user-logs.json"))

        let rules = try fixture.load(user: userDir)
        #expect(rules.map(\.id) == ["user-caches", "user-logs"])
    }
}
