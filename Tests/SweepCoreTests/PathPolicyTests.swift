import Foundation
import Testing
@testable import SweepCore

@Suite("PathPolicy: verdicts")
struct PathPolicyTests {
    private func cachesRule() -> Rule {
        Rule(id: "user-caches", title: "Caches", category: .system, risk: .safe,
             kind: .glob, roots: ["~/Library/Caches/*"], deletion: .trash)
    }

    private func trashRule() -> Rule {
        Rule(id: "trash", title: "Trash", category: .trash, risk: .caution,
             kind: .trash, roots: [], deletion: .permanent)
    }

    @Test("a regular cache item is allowed")
    func allowedCache() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/com.example/cache.db", ageDays: 2)

        let policy = try fixture.policy()
        let item = fixture.url("Library/Caches/com.example")
        let verdict = policy.verdict(
            for: item, rule: cachesRule(), newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .allowed)
    }

    @Test("denylist takes precedence over allowlist")
    func denylistWins() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Documents/secret.txt", ageDays: 2)

        let policy = try fixture.policy()
        let item = fixture.url("Documents/secret.txt")
        let verdict = policy.verdict(
            for: item, rule: cachesRule(), newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .denied(.denylist))
    }

    @Test("a similar name is not treated as denylist")
    func denylistIsComponentWise() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Logs/Keychains/report.log", ageDays: 2)

        let policy = try fixture.policy()
        let item = fixture.url("Library/Logs/Keychains")
        let rule = Rule(id: "user-logs", title: "Logs", category: .system, risk: .safe,
                        kind: .glob, roots: ["~/Library/Logs/*"], deletion: .trash)
        let verdict = policy.verdict(
            for: item, rule: rule, newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .allowed)
    }

    @Test("a symlink in the middle of a path is forbidden")
    func symlinkInPath() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.directory("Library/Logs/Inner")
        try fixture.symlink("Library/Application Support/Evil", to: fixture.url("Library/Logs").path)

        let policy = try fixture.policy()
        let rule = Rule(id: "app-support-caches", title: "ASC", category: .system, risk: .safe,
                        kind: .glob,
                        roots: ["~/Library/Application Support/*/Caches/*"], deletion: .trash)
        let verdict = policy.verdict(
            for: fixture.url("Library/Application Support/Evil/Inner"),
            rule: rule, newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .denied(.symlinkInPath))
    }

    @Test("a path inside a bundle is forbidden, the bundle itself is not")
    func bundleAncestor() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Caches/Foo.app/Contents/Info.plist", bytes: 12, ageDays: 2)
        try fixture.file("Library/Caches/Foo.app/Contents/Resources/x", ageDays: 2)
        try fixture.file("Library/Caches/Bar", ageDays: 2)

        let policy = try fixture.policy()
        let inside = Rule(id: "inside", title: "Inside", category: .system, risk: .safe,
                          kind: .glob, roots: ["~/Library/Caches/*.app/*"], deletion: .trash)
        let leaf = policy.verdict(
            for: fixture.url("Library/Caches/Foo.app"), rule: cachesRule(),
            newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(leaf == .allowed)

        let inner = policy.verdict(
            for: fixture.url("Library/Caches/Foo.app/Contents"), rule: inside,
            newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(inner == .denied(.bundleAncestor))
    }

    @Test("an immutable file is skipped")
    func immutableFile() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let file = try fixture.file("Library/Caches/locked.bin", ageDays: 2)
        chflags(file.path, UInt32(UF_IMMUTABLE))
        defer { chflags(file.path, 0) }

        let policy = try fixture.policy()
        let rule = Rule(id: "cache-files", title: "Cache files", category: .system, risk: .safe,
                        kind: .glob, roots: ["~/Library/Caches/*"], deletion: .trash)
        let verdict = policy.verdict(
            for: file, rule: rule, newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .denied(.immutableFlags))
    }

    @Test("explicitlyApproved allows Documents but not denylist")
    func explicitApproval() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Documents/big.bin", bytes: 16_384, ageDays: 200)
        try fixture.file("Library/Keychains/big.bin", bytes: 16_384, ageDays: 200)

        let policy = try fixture.policy()
        let large = Rule(
            id: "large-files", title: "Large", category: .files, risk: .caution,
            kind: .largeFiles,
            roots: ["~/Documents/**", "~/Library/Keychains/**"], deletion: .trash)
        let old = Date().addingTimeInterval(-200 * 86_400)

        #expect(policy.verdict(
            for: fixture.url("Documents/big.bin"), rule: large,
            newestMTime: old, now: Date(), mode: .explicitlyApproved) == .allowed)
        #expect(policy.verdict(
            for: fixture.url("Library/Keychains/big.bin"), rule: large,
            newestMTime: old, now: Date(), mode: .explicitlyApproved) == .denied(.denylist))
        #expect(policy.verdict(
            for: fixture.url("Documents/big.bin"), rule: large,
            newestMTime: old, now: Date(), mode: .deletable) == .denied(.denylist))
    }

    @Test("a recent item is rejected for glob and allowed for trash")
    func freshness() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.directory("Library/Caches/com.example")
        try fixture.directory(".Trash/item")

        let policy = try fixture.policy()
        let now = Date()

        let cache = policy.verdict(
            for: fixture.url("Library/Caches/com.example"), rule: cachesRule(),
            newestMTime: now.addingTimeInterval(-60), now: now)
        #expect(cache == .denied(.tooRecent))

        let trash = policy.verdict(
            for: fixture.url(".Trash/item"), rule: trashRule(),
            newestMTime: now.addingTimeInterval(-1), now: now)
        #expect(trash == .allowed)
    }

    @Test("simulator devices are protected from file deletion")
    func simulatorDevicesDenied() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.directory("Library/Developer/CoreSimulator/Devices/ABC-123")

        let policy = try fixture.policy()
        let rule = Rule(id: "simulator-caches", title: "Sim", category: .developer, risk: .safe,
                        kind: .glob, roots: ["~/Library/Developer/CoreSimulator/Caches/*"],
                        deletion: .trash)
        let verdict = policy.verdict(
            for: fixture.url("Library/Developer/CoreSimulator/Devices/ABC-123"),
            rule: rule, newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .denied(.denylist))
    }

    @Test("M4: new roots are allowed, foreign containers are not")
    func m4Roots() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Application Support/MobileSync/Backup/abc/Manifest.db", ageDays: 2)
        try fixture.file("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/x.pdf", ageDays: 2)
        try fixture.file("Library/Containers/com.other.app/Data/Library/Caches/x", ageDays: 2)
        try fixture.age("Library", days: 2)

        let policy = try fixture.policy()
        let now = Date()

        let backups = Rule(id: "ios-backups", title: "b", category: .system, risk: .caution,
                           kind: .glob, roots: ["~/Library/Application Support/MobileSync/Backup/*"],
                           deletion: .trash)
        #expect(policy.verdict(
            for: fixture.url("Library/Application Support/MobileSync/Backup/abc"),
            rule: backups, newestMTime: now.addingTimeInterval(-7200), now: now) == .allowed)

        let mail = Rule(id: "mail-attachments", title: "m", category: .system, risk: .caution,
                        kind: .glob,
                        roots: ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*"],
                        deletion: .trash)
        #expect(policy.verdict(
            for: fixture.url("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/x.pdf"),
            rule: mail, newestMTime: now.addingTimeInterval(-7200), now: now) == .allowed)

        #expect(policy.verdict(
            for: fixture.url("Library/Containers/com.other.app/Data/Library/Caches/x"),
            rule: mail, newestMTime: now.addingTimeInterval(-7200), now: now)
            == .denied(.outsideAllowlist))
    }

    @Test("Sweep data is protected")
    func protectedData() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("Library/Application Support/Sweep/Journal/journal.jsonl", ageDays: 2)

        let policy = try fixture.policy()
        let rule = Rule(id: "asc", title: "ASC", category: .system, risk: .safe,
                        kind: .glob, roots: ["~/Library/Application Support/*/Caches/*"],
                        deletion: .trash)
        let verdict = policy.verdict(
            for: fixture.url("Library/Application Support/Sweep/Journal"),
            rule: rule, newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .denied(.protectedData))
    }

    @Test("a path outside the allowlist is rejected")
    func outsideAllowlist() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.directory("Library/Saved Application State")

        let policy = try fixture.policy()
        let verdict = policy.verdict(
            for: fixture.url("Library/Saved Application State"), rule: cachesRule(),
            newestMTime: Date().addingTimeInterval(-7200), now: Date())
        #expect(verdict == .denied(.outsideAllowlist))
    }

    @Test("identity distinguishes different files and matches for hardlinks")
    func identity() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let first = try fixture.file("Library/Caches/a/f.bin", ageDays: 2)
        try fixture.hardlink("Library/Caches/b/f.bin", to: first)
        let second = fixture.url("Library/Caches/b/f.bin")

        let policy = try fixture.policy()
        let a = try #require(policy.identity(of: first))
        let b = try #require(policy.identity(of: second))
        #expect(a.inode == b.inode)
        #expect(a.device == b.device)
    }

    @Test("rootPatterns for trash are the direct children of Trash")
    func trashRootPatterns() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let policy = try fixture.policy()
        #expect(policy.rootPatterns(for: trashRule()) == [fixture.home.path + "/.Trash/*"])
        #expect(policy.rootPatterns(for: cachesRule()) == [fixture.home.path + "/Library/Caches/*"])
    }
}
