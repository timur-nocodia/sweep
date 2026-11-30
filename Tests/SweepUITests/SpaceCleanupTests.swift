import Foundation
import Testing
import SweepCore
@testable import SweepUI

@MainActor
@Suite("Space cleanup")
struct SpaceCleanupTests {
    private final class TestTrash: Trashing, @unchecked Sendable {
        let root: URL
        init(root: URL) { self.root = root }

        func trash(_ url: URL) throws -> URL {
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true)
            let target = root.appendingPathComponent(
                "\(url.lastPathComponent)-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    private func setup() throws -> (home: URL, dependencies: SpaceCleanupDependencies, trash: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepSpace-\(UUID().uuidString)", isDirectory: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        let support = home.appendingPathComponent(
            "Library/Application Support/Sweep", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let canonical = PathUtils.canonical(home)
        let policy = try PathPolicy.standard(home: canonical, support: support)
        let journal = try Journal(url: base.appendingPathComponent("Journal/journal.jsonl"))
        let trash = base.appendingPathComponent("trash", isDirectory: true)
        return (
            canonical,
            SpaceCleanupDependencies(
                policy: policy,
                journal: journal,
                trashing: TestTrash(root: trash),
                clock: { Date() }),
            trash
        )
    }

    private func item(_ url: URL) -> SpaceCleanItem {
        let measurement = SizeCalculator().measure(url, registry: InodeRegistry())!
        return SpaceCleanItem(
            url: url,
            isDirectory: measurement.isDirectory,
            allocatedBytes: measurement.allocatedBytes,
            fileCount: measurement.fileCount,
            newestMTime: measurement.newestMTime,
            identity: measurement.identity,
            context: .explorerFile)
    }

    @Test("fresh file is moved to Trash and restored by undo")
    func cleanAndUndoFreshFile() async throws {
        let env = try setup()
        defer { try? FileManager.default.removeItem(
            at: env.home.deletingLastPathComponent()) }
        let file = env.home.appendingPathComponent("fresh.bin")
        try Data(repeating: 0x41, count: 2048).write(to: file)

        let model = SpaceCleanupModel(dependencies: env.dependencies)
        var cleaned: Set<String> = []
        var restored = false
        model.onCleaned = { cleaned = $0 }
        model.onRestored = { restored = true }
        model.prepare(items: [item(file)], title: "Test")
        #expect(model.state == .confirming)

        await model.clean()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(model.report?.succeeded.count == 1)
        #expect(cleaned == [file.path])

        await model.undo()
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(restored)
    }

    @Test("protected .ssh is excluded from cleanup")
    func deniesSSH() throws {
        let env = try setup()
        defer { try? FileManager.default.removeItem(
            at: env.home.deletingLastPathComponent()) }
        let ssh = env.home.appendingPathComponent(".ssh/config")
        try FileManager.default.createDirectory(
            at: ssh.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("host".utf8).write(to: ssh)

        let model = SpaceCleanupModel(dependencies: env.dependencies)
        model.prepare(items: [item(ssh)], title: "Test")
        #expect(model.state == .failed("policyDeniedAll"))
        #expect(model.denied.first?.reason == .credentials)
    }
}
