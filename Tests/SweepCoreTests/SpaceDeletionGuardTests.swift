import Foundation
import Testing
@testable import SweepCore

@Suite("Space deletion guard")
struct SpaceDeletionGuardTests {
    private func guardFor(_ fixture: HomeFixture) throws -> SpaceDeletionGuard {
        let policy = try fixture.policy()
        return SpaceDeletionGuard(
            home: fixture.home,
            deny: policy.deny,
            protectedPaths: policy.protectedPaths,
            trashRoot: policy.trashRoot)
    }

    @Test("denies credentials, VCS, app data, runtime data, packages, and Trash")
    func deniesSensitivePaths() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let guardrail = try guardFor(fixture)
        let ssh = try fixture.file(".ssh/config")
        let git = try fixture.file(".git/HEAD")
        let appData = try fixture.file("Library/Application Support/App/data")
        let colima = try fixture.file(".colima/disk")
        try fixture.directory("Project.xcodeproj")
        let package = fixture.url("Project.xcodeproj")
        let trash = try fixture.file(".Trash/old")

        #expect(guardrail.check(ssh, context: .explorerFile) == .credentials)
        #expect(guardrail.check(git, context: .explorerFile) == .vcsMetadata)
        #expect(guardrail.check(appData, context: .explorerFile) == .appData)
        #expect(guardrail.check(colima, context: .explorerFile) == .runtimeData)
        #expect(guardrail.check(package, context: .explorerFile) == .package)
        #expect(guardrail.check(trash, context: .explorerFile) == .trashRoot)
        #expect(guardrail.check(URL(fileURLWithPath: "/tmp/outside"),
                                context: .explorerFile) == .outsideHome)
    }

    @Test("allows only the exact container cache")
    func containerCacheOnly() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let guardrail = try guardFor(fixture)
        let cache = try fixture.file(
            "Library/Containers/com.example.app/Data/Library/Caches/cache.db")
        let data = try fixture.file(
            "Library/Containers/com.example.app/Data/Documents/secret")
        #expect(guardrail.check(cache, context: .containerCache) == nil)
        #expect(guardrail.check(data, context: .containerCache) == .appData)
        #expect(guardrail.check(cache, context: .explorerFile) == nil)
        #expect(guardrail.check(data, context: .explorerFile) == .appData)
    }

    @Test("validates the worktree token, not just the URL")
    func worktreeTokenValidation() throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let guardrail = try guardFor(fixture)
        let main = fixture.url("repo")
        let gitdir = main.appendingPathComponent(".git/worktrees/wt", isDirectory: true)
        try FileManager.default.createDirectory(at: gitdir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/topic\n".utf8).write(
            to: gitdir.appendingPathComponent("HEAD"))
        let worktree = fixture.url("repo-wt")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data("gitdir: \(gitdir.path)\n".utf8).write(
            to: worktree.appendingPathComponent(".git"))

        let token = RecognizedWorktree(root: worktree)
        #expect(guardrail.check(worktree, context: .worktree(token)) == nil)

        try fixture.directory("normal")
        let normal = fixture.url("normal")
        let forged = RecognizedWorktree(root: normal)
        #expect(guardrail.check(normal, context: .worktree(forged)) == .notWorktree)
    }
}
