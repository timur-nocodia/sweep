import Foundation

/// One entry at the current level of the explorer.
public struct DiskEntry: Identifiable, Sendable, Equatable {
    public var id: String { url.path }
    public let url: URL
    public let isDirectory: Bool
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let newestMTime: Date
    public let identity: ItemIdentity
    public let permissionDenied: Bool

    public init(
        url: URL,
        isDirectory: Bool,
        allocatedBytes: Int64,
        fileCount: Int,
        newestMTime: Date,
        identity: ItemIdentity,
        permissionDenied: Bool
    ) {
        self.url = url
        self.isDirectory = isDirectory
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.newestMTime = newestMTime
        self.identity = identity
        self.permissionDenied = permissionDenied
    }
}

public enum DiskScanEvent: Sendable {
    case progress(currentPath: String, processed: Int)
    case cancelled
    case finished([DiskEntry])
}

public enum DiskScanError: Error, Equatable, Sendable {
    case unreadable(String)
}

public protocol DiskLevelScanning: Sendable {
    func scanLevel(
        at directory: URL,
        isCancelled: @escaping @Sendable () -> Bool
    ) -> AsyncThrowingStream<DiskScanEvent, Error>
}

/// Scans only immediate children; sizes are computed recursively.
public struct SystemDiskLevelScanner: DiskLevelScanning {
    public init() {}

    public func scanLevel(
        at directory: URL,
        isCancelled: @escaping @Sendable () -> Bool
    ) -> AsyncThrowingStream<DiskScanEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let fm = FileManager.default
                    let children: [URL]
                    do {
                        children = try fm.contentsOfDirectory(
                            at: directory,
                            includingPropertiesForKeys: nil,
                            options: [])
                    } catch {
                        throw DiskScanError.unreadable(directory.path)
                    }

                    let calculator = SizeCalculator()
                    let registry = InodeRegistry()
                    var entries: [DiskEntry] = []
                    entries.reserveCapacity(children.count)

                    for (index, child) in children.enumerated() {
                        if isCancelled() || Task.isCancelled {
                            continuation.yield(.cancelled)
                            continuation.finish()
                            return
                        }

                        var info = stat()
                        guard lstat(child.path, &info) == 0 else { continue }
                        if (info.st_mode & UInt16(S_IFMT)) == UInt16(S_IFLNK) {
                            continue
                        }

                        guard let measurement = calculator.measure(
                            child, registry: registry, isCancelled: isCancelled)
                        else {
                            if isCancelled() || Task.isCancelled {
                                continuation.yield(.cancelled)
                                continuation.finish()
                                return
                            }
                            continue
                        }

                        entries.append(DiskEntry(
                            url: child,
                            isDirectory: measurement.isDirectory,
                            allocatedBytes: measurement.allocatedBytes,
                            fileCount: measurement.fileCount,
                            newestMTime: measurement.newestMTime,
                            identity: measurement.identity,
                            permissionDenied: measurement.permissionDenied))

                        continuation.yield(.progress(currentPath: child.path, processed: index + 1))
                    }

                    entries.sort {
                        if $0.allocatedBytes != $1.allocatedBytes {
                            return $0.allocatedBytes > $1.allocatedBytes
                        }
                        return $0.url.lastPathComponent.localizedStandardCompare(
                            $1.url.lastPathComponent) == .orderedAscending
                    }
                    continuation.yield(.finished(entries))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
