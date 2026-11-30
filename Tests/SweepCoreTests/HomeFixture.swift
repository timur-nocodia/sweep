import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Temporary home directory with a typical set of paths.
final class HomeFixture {
    let home: URL
    let support: URL
    /// Stand-in for the system volume (`/Applications`, `/Library`) for uninstaller tests.
    let system: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SweepFixture-\(UUID().uuidString)", isDirectory: true)
        let provisional = base.appendingPathComponent("home", isDirectory: true)
        let provisionalSystem = base.appendingPathComponent("system", isDirectory: true)
        try FileManager.default.createDirectory(at: provisional, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: provisionalSystem, withIntermediateDirectories: true)
        home = PathUtils.canonical(provisional)
        system = PathUtils.canonical(provisionalSystem)
        support = home.appendingPathComponent("Library/Application Support/Sweep", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: home.deletingLastPathComponent())
    }

    func url(_ relative: String) -> URL {
        home.appendingPathComponent(relative)
    }

    func systemURL(_ relative: String) -> URL {
        system.appendingPathComponent(relative)
    }

    func directory(_ relative: String) throws {
        try FileManager.default.createDirectory(at: url(relative), withIntermediateDirectories: true)
    }

    @discardableResult
    func file(_ relative: String, bytes: Int = 1024, ageDays: Double = 10) throws -> URL {
        let target = url(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: target)
        try age(relative, days: ageDays)
        return target
    }

    func hardlink(_ relative: String, to existing: URL) throws {
        let target = url(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: existing, to: target)
    }

    func symlink(_ relative: String, to destination: String) throws {
        let target = url(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: URL(fileURLWithPath: destination))
    }

    func age(_ relative: String, days: Double) throws {
        try setAge(url(relative), days: days)
    }

    private func setAge(_ target: URL, days: Double) throws {
        let date = Date().addingTimeInterval(-days * 86_400)
        var paths = [target]
        if let enumerator = FileManager.default.enumerator(at: target, includingPropertiesForKeys: nil) {
            while let child = enumerator.nextObject() as? URL { paths.append(child) }
        }
        for path in paths.reversed() {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path.path)
        }
    }

    /// File in the system volume (for example, `/Library/LaunchDaemons/...`).
    @discardableResult
    func systemFile(_ relative: String, bytes: Int = 1024, ageDays: Double = 10) throws -> URL {
        let target = systemURL(relative)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: target)
        try setAge(target, days: ageDays)
        return target
    }

    func app(_ relative: String, bundleID: String, executableBytes: Int = 4096) throws -> URL {
        try makeApp(at: url(relative), bundleID: bundleID, executableBytes: executableBytes)
    }

    func systemApp(_ relative: String, bundleID: String, executableBytes: Int = 4096) throws -> URL {
        try makeApp(at: systemURL(relative), bundleID: bundleID, executableBytes: executableBytes)
    }

    private func makeApp(at target: URL, bundleID: String, executableBytes: Int) throws -> URL {
        let contents = target.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("MacOS", isDirectory: true),
            withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": target.deletingPathExtension().lastPathComponent,
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        try Data(repeating: 0x7F, count: executableBytes)
            .write(to: contents.appendingPathComponent("MacOS/Binary"))
        return target
    }

    func policy(freshness: TimeInterval = 300, systemRoot: URL? = nil) throws -> PathPolicy {
        let standard = try PathPolicy.standard(
            home: home, support: support, systemRoot: systemRoot ?? system)
        return PathPolicy(
            home: standard.home,
            allow: standard.allow,
            deny: standard.deny,
            denyForDeletion: standard.denyForDeletion,
            protectedPaths: standard.protectedPaths,
            trashRoot: standard.trashRoot,
            freshnessWindow: freshness,
            systemRoot: standard.systemRoot
        )
    }

    func catalogRules() throws -> [Rule] {
        let bundled = try #require(SweepResources.rulesV1)
        return try RuleCatalog.load(
            bundled: bundled, user: nil, home: home, allow: try SweepDefaults.allow(home: home))
    }
}
