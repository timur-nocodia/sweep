import Foundation

public enum TrashError: Error, Equatable, Sendable {
    case noResultingURL(String)
}

/// The real Trash via FileManager.
public struct SystemTrash: Trashing {
    public init() {}

    public func trash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let resulting = resulting as URL? else {
            throw TrashError.noResultingURL(url.path)
        }
        return resulting
    }
}

/// Trash for tests and hermetic runs: moves items into the given directory.
public struct FixtureTrash: Trashing {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func trash(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = root.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}
