import Foundation
import Testing
@testable import SweepCore

@Suite("Disk scanner")
struct DiskScannerTests {
    private func collect(
        _ stream: AsyncThrowingStream<DiskScanEvent, Error>
    ) async throws -> (entries: [DiskEntry], cancelled: Bool) {
        var entries: [DiskEntry] = []
        var cancelled = false
        for try await event in stream {
            switch event {
            case .progress: break
            case .cancelled: cancelled = true
            case .finished(let value): entries = value
            }
        }
        return (entries, cancelled)
    }

    @Test("sorts children by size and counts files")
    func sortsBySize() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("root/small/a", bytes: 100, ageDays: 3)
        try fixture.file("root/large/b", bytes: 9_000, ageDays: 3)
        try fixture.file("root/large/c", bytes: 1_000, ageDays: 3)
        try fixture.directory("root/empty")
        try fixture.age("root", days: 3)

        let result = try await collect(
            SystemDiskLevelScanner().scanLevel(
                at: fixture.url("root"), isCancelled: { false }))
        #expect(result.cancelled == false)
        #expect(result.entries.map(\.url.lastPathComponent) == ["large", "small", "empty"])
        let large = try #require(result.entries.first)
        #expect(large.isDirectory)
        #expect(large.allocatedBytes >= 10_000)
        #expect(large.fileCount == 2)
    }

    @Test("does not follow a symlink")
    func skipsSymlink() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("root/real/a", bytes: 100, ageDays: 3)
        try fixture.symlink("root/link", to: fixture.url("root/real").path)
        let result = try await collect(
            SystemDiskLevelScanner().scanLevel(
                at: fixture.url("root"), isCancelled: { false }))
        #expect(result.entries.map(\.url.lastPathComponent) == ["real"])
    }

    @Test("counts a hardlink once")
    func hardlinksOnce() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let original = try fixture.file("root/a/file", bytes: 8_000, ageDays: 3)
        try fixture.hardlink("root/b/file", to: original)
        try fixture.age("root", days: 3)
        let result = try await collect(
            SystemDiskLevelScanner().scanLevel(
                at: fixture.url("root"), isCancelled: { false }))
        let total = result.entries.reduce(0) { $0 + $1.allocatedBytes }
        #expect(total < 16_000)
    }

    @Test("marks denied access but does not crash")
    func permissionDenied() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        let locked = try fixture.file("root/locked/a", bytes: 100, ageDays: 3)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: locked.deletingLastPathComponent().path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: locked.deletingLastPathComponent().path)
        }
        let result = try await collect(
            SystemDiskLevelScanner().scanLevel(
                at: fixture.url("root"), isCancelled: { false }))
        #expect(result.entries.contains { $0.permissionDenied })
    }

    @Test("cancellation does not wait for the whole tree")
    func cancelsBeforeScan() async throws {
        let fixture = try HomeFixture()
        defer { fixture.cleanup() }
        try fixture.file("root/a", bytes: 100, ageDays: 3)
        let result = try await collect(
            SystemDiskLevelScanner().scanLevel(
                at: fixture.url("root"), isCancelled: { true }))
        #expect(result.cancelled)
        #expect(result.entries.isEmpty)
    }
}
