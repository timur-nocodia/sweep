import Foundation
import Testing
@testable import SweepCore

@Suite("Dev scanner")
struct DevScannerTests {
    private final class FakeGit: GitRunning, @unchecked Sendable {
        var merged = true
        var dirty = false
        var unknown = false
        var lastCommit = Date().addingTimeInterval(-86_400)

        func run(_ arguments: [String], in directory: URL) async -> GitResult {
            if unknown {
                return GitResult(exitCode: 1, stdout: "", stderr: "no git", timedOut: false)
            }
            switch arguments.first {
            case "status":
                return GitResult(
                    exitCode: 0, stdout: dirty ? " M file" : "",
                    stderr: "", timedOut: false)
            case "log":
                return GitResult(
                    exitCode: 0,
                    stdout: "\(Int(lastCommit.timeIntervalSince1970))",
                    stderr: "", timedOut: false)
            case "symbolic-ref":
                return GitResult(
                    exitCode: 0, stdout: "refs/remotes/origin/main",
                    stderr: "", timedOut: false)
            case "merge-base":
                return GitResult(
                    exitCode: merged ? 0 : 1, stdout: "",
                    stderr: "", timedOut: false)
            default:
                return GitResult(exitCode: 0, stdout: "", stderr: "", timedOut: false)
            }
        }
    }

    private final class FakeDocker: DockerContextProbing, @unchecked Sendable {
        var info: DockerContextInfo
        init(info: DockerContextInfo) { self.info = info }
        func probe() async -> DockerContextInfo? { info }
    }

    private final class FakeLocator: ExecutableLocating, @unchecked Sendable {
        var executables: [String: URL] = [:]
        func locate(_ name: String) -> URL? { executables[name] }
    }

    private struct FakeProcess: ProcessRunning {
        func run(executable: URL, arguments: [String], timeout: TimeInterval) async -> ProcessResult {
            ProcessResult(exitCode: 0, stdout: "/tmp/store", stderr: "", timedOut: false)
        }
    }

    private func setup(
        os: String = "Docker Desktop 4.38"
    ) throws -> (HomeFixture, FakeGit, FakeDocker, FakeLocator, SystemDevScanner) {
        let fixture = try HomeFixture()
        try fixture.file(
            "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
            bytes: 4096, ageDays: 3)
        try fixture.file(
            "Library/Containers/com.example.app/Data/Library/Caches/cache.db",
            bytes: 2048, ageDays: 3)
        try fixture.directory("dev/repo-wt")
        let gitdir = fixture.url("repo/.git/worktrees/wt")
        try FileManager.default.createDirectory(at: gitdir, withIntermediateDirectories: true)
        try Data("ref: refs/heads/topic\n".utf8).write(
            to: gitdir.appendingPathComponent("HEAD"))
        try Data("gitdir: \(gitdir.path)\n".utf8).write(
            to: fixture.url("dev/repo-wt/.git"))
        try fixture.file("dev/repo-wt/file", bytes: 1024, ageDays: 1)
        try fixture.age("dev", days: 1)
        try fixture.age("Library/Containers", days: 3)

        let git = FakeGit()
        let docker = FakeDocker(info: DockerContextInfo(
            context: "desktop-linux",
            endpoint: "/Users/test/.docker/run/docker.sock",
            daemonRunning: true,
            operatingSystem: os,
            binary: URL(fileURLWithPath: "/usr/local/bin/docker")))
        let locator = FakeLocator()
        locator.executables["docker"] = URL(fileURLWithPath: "/usr/local/bin/docker")
        let scanner = SystemDevScanner(
            home: fixture.home,
            git: git,
            docker: docker,
            process: FakeProcess(),
            executables: locator)
        return (fixture, git, docker, locator, scanner)
    }

    private func scan(_ scanner: SystemDevScanner, roots: [URL]) async throws -> DevScanResult {
        var result: DevScanResult?
        for try await event in scanner.scan(roots: roots, isCancelled: { false }) {
            if case .finished(let value) = event { result = value }
        }
        return try #require(result)
    }

    @Test("finds Docker, the container cache, and a merged worktree")
    func findsFindings() async throws {
        let (fixture, _, _, _, scanner) = try setup()
        defer { fixture.cleanup() }
        let result = try await scan(scanner, roots: [fixture.url("dev")])
        #expect(result.findings.contains { finding in
            if case .runtime(.docker) = finding.kind { return true }
            return false
        })
        #expect(result.findings.contains { finding in
            if case .appContainer("com.example.app") = finding.kind {
                return finding.cacheBytes ?? 0 > 0
            }
            return false
        })
        let worktree = try #require(result.findings.first { finding in
            if case .worktree = finding.kind { return true }
            return false
        })
        #expect(worktree.statuses.contains(.merged))
        #expect(worktree.canCleanWorktree)
        #expect(worktree.recognizedWorktree != nil)
        #expect(result.issues.isEmpty)
    }

    @Test("Docker with a foreign OS does not allow prune")
    func dockerContextMismatch() async throws {
        let (fixture, _, _, _, scanner) = try setup(os: "Ubuntu 24.04")
        defer { fixture.cleanup() }
        let result = try await scan(scanner, roots: [])
        let docker = try #require(result.findings.first { finding in
            if case .runtime(.docker) = finding.kind { return true }
            return false
        })
        #expect(docker.pruneAvailability == .disabled(
            .dockerContextMismatch,
            PruneTarget(
                runtime: .docker,
                context: "desktop-linux",
                endpoint: "/Users/test/.docker/run/docker.sock",
                operatingSystem: "Ubuntu 24.04")))
    }

    @Test("unknown git disables worktree removal")
    func unknownGit() async throws {
        let (fixture, git, _, _, scanner) = try setup()
        defer { fixture.cleanup() }
        git.unknown = true
        let result = try await scan(scanner, roots: [fixture.url("dev")])
        let worktree = try #require(result.findings.first { finding in
            if case .worktree = finding.kind { return true }
            return false
        })
        #expect(!worktree.canCleanWorktree)
        #expect(worktree.cleanDisabledReason == .gitUnavailable)
        #expect(worktree.statuses.contains(.unknown))
    }
}
