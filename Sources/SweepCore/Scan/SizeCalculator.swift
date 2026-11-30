import Darwin
import Foundation

/// Hardlink deduplication within a single scan.
public final class InodeRegistry: @unchecked Sendable {
    private struct Key: Hashable {
        let device: UInt64
        let inode: UInt64
    }

    private var seen: Set<Key> = []

    public init() {}

    /// `true` if the file should be counted (the first reference to the inode).
    func claim(device: UInt64, inode: UInt64, linkCount: UInt16) -> Bool {
        guard linkCount > 1 else { return true }
        let key = Key(device: device, inode: inode)
        if seen.contains(key) { return false }
        seen.insert(key)
        return true
    }
}

public struct Measurement: Sendable, Equatable {
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let newestMTime: Date
    public let isDirectory: Bool
    public let identity: ItemIdentity
    public let permissionDenied: Bool
}

public struct SizeCalculator: Sendable {
    public init() {}

    /// Counts allocated blocks, the number of files, and the maximum mtime over the subtree.
    public func measure(
        _ url: URL,
        registry: InodeRegistry,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> Measurement? {
        guard !isCancelled() else { return nil }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let identity = ItemIdentity(
            device: UInt64(info.st_dev),
            inode: UInt64(info.st_ino),
            mode: UInt32(info.st_mode)
        )
        let isDirectory = (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFDIR)

        var bytes: Int64 = 0
        var fileCount = 0
        var newest = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        var denied = false

        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey,
        ]

        if isDirectory {
            var directoryInfo = info
            if (directoryInfo.st_mode & UInt16(S_IFMT)) == UInt16(S_IFLNK) { return nil }

            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in
                    denied = true
                    return true
                }
            )

            while let child = enumerator?.nextObject() as? URL {
                if isCancelled() { return nil }
                let values = try? child.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true { continue }

                if let modified = values?.contentModificationDate, modified > newest {
                    newest = modified
                }
                if values?.isDirectory == true { continue }
                guard values?.isRegularFile == true else { continue }

                var childInfo = stat()
                guard lstat(child.path, &childInfo) == 0 else {
                    denied = true
                    continue
                }
                let claimed = registry.claim(
                    device: UInt64(childInfo.st_dev),
                    inode: UInt64(childInfo.st_ino),
                    linkCount: UInt16(childInfo.st_nlink)
                )
                guard claimed else { continue }

                let size = values?.totalFileAllocatedSize ?? values?.fileSize ?? Int(childInfo.st_size)
                bytes += Int64(size)
                fileCount += 1
            }
        } else {
            let size = Int(info.st_blocks) * 512
            bytes = Int64(size)
            fileCount = 1
        }

        return Measurement(
            allocatedBytes: bytes,
            fileCount: fileCount,
            newestMTime: newest,
            isDirectory: isDirectory,
            identity: identity,
            permissionDenied: denied
        )
    }
}
