import Darwin
import Foundation
import SweepCore

/// Folders the app requests access to during onboarding.
public enum StandardFolder: String, CaseIterable, Identifiable, Sendable {
    case downloads
    case documents
    case desktop
    case movies

    public var id: String { rawValue }

    public func url(home: URL) -> URL {
        switch self {
        case .downloads:
            return home.appendingPathComponent("Downloads", isDirectory: true)
        case .documents:
            return home.appendingPathComponent("Documents", isDirectory: true)
        case .desktop:
            return home.appendingPathComponent("Desktop", isDirectory: true)
        case .movies:
            return home.appendingPathComponent("Movies", isDirectory: true)
        }
    }
}

public enum DirectoryAccess: Equatable, Sendable {
    case accessible
    case missing
    case denied
}

public protocol DirectoryProbing: Sendable {
    func access(to url: URL) -> DirectoryAccess
}

/// Access check via `opendir`: TCC shows the system prompt
/// on the first attempt to open the folder; the file list is not read.
public struct SystemDirectoryProbe: DirectoryProbing {
    public init() {}

    public func access(to url: URL) -> DirectoryAccess {
        guard let directory = opendir(url.path) else {
            return errno == ENOENT ? .missing : .denied
        }
        closedir(directory)
        return .accessible
    }
}

public struct PermissionStatus: Equatable, Sendable {
    public var folders: [StandardFolder: Bool]
    public var fullDiskAccess: Bool

    public init(
        folders: [StandardFolder: Bool] = [:],
        fullDiskAccess: Bool = false
    ) {
        self.folders = folders
        self.fullDiskAccess = fullDiskAccess
    }

    public var foldersChecked: Bool { !folders.isEmpty }

    public var foldersGranted: Bool {
        foldersChecked && folders.values.allSatisfy { $0 }
    }
}

public protocol PermissionChecking: Sendable {
    func requestFolderAccess() async -> PermissionStatus
    func refreshFullDiskAccess() async -> Bool
}

public struct PermissionChecker: PermissionChecking {
    private let home: URL
    private let probe: any DirectoryProbing
    private let protectedPaths: [URL]

    public init(
        home: URL = AppPaths.live().home,
        probe: any DirectoryProbing = SystemDirectoryProbe()
    ) {
        self.home = home
        self.probe = probe
        self.protectedPaths = [
            "~/Library/Safari",
            "~/Library/Mail",
            "~/Library/Application Support/MobileSync",
        ].map { URL(fileURLWithPath: PathUtils.expand($0, home: home)) }
    }

    /// Opens the folders one by one: macOS shows TCC prompts if access has not been decided yet.
    public func requestFolderAccess() async -> PermissionStatus {
        let home = home
        let probe = probe
        let protectedPaths = protectedPaths
        return await Task.detached(priority: .userInitiated) {
            var folders: [StandardFolder: Bool] = [:]
            for folder in StandardFolder.allCases {
                // A missing folder does not require access.
                folders[folder] = probe.access(to: folder.url(home: home)) != .denied
            }
            return PermissionStatus(
                folders: folders,
                fullDiskAccess: Self.containsAccessibleProtectedPath(
                    probe: probe, paths: protectedPaths))
        }.value
    }

    public func refreshFullDiskAccess() async -> Bool {
        let probe = probe
        let protectedPaths = protectedPaths
        return await Task.detached(priority: .userInitiated) {
            Self.containsAccessibleProtectedPath(probe: probe, paths: protectedPaths)
        }.value
    }

    private static func containsAccessibleProtectedPath(
        probe: any DirectoryProbing,
        paths: [URL]
    ) -> Bool {
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return false }
        return existing.contains { probe.access(to: $0) == .accessible }
    }
}
