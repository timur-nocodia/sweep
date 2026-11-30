import Foundation

/// File identity at check time: guards against path swapping between scan and deletion.
public struct ItemIdentity: Sendable, Equatable, Codable {
    public let device: UInt64
    public let inode: UInt64
    public let mode: UInt32

    public init(device: UInt64, inode: UInt64, mode: UInt32) {
        self.device = device
        self.inode = inode
        self.mode = mode
    }
}

/// Top-level item in the scan result.
public struct ScanItem: Identifiable, Sendable, Equatable {
    public var id: String { "\(ruleID):\(url.path)" }

    public let ruleID: String
    public let url: URL
    public let isDirectory: Bool
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let newestMTime: Date
    public let identity: ItemIdentity
    /// For `kind: bundle`: the `CFBundleIdentifier` the item belongs to.
    public let bundleIdentifier: String?

    public init(
        ruleID: String,
        url: URL,
        isDirectory: Bool,
        allocatedBytes: Int64,
        fileCount: Int,
        newestMTime: Date,
        identity: ItemIdentity,
        bundleIdentifier: String? = nil
    ) {
        self.ruleID = ruleID
        self.url = url
        self.isDirectory = isDirectory
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.newestMTime = newestMTime
        self.identity = identity
        self.bundleIdentifier = bundleIdentifier
    }

    /// Leaf `.app` application (not a remainder inside libraries).
    public var isApplicationBundle: Bool {
        isDirectory && url.pathExtension.lowercased() == "app"
    }
}

public enum WarningCode: String, Codable, Sendable {
    case permissionDenied
    case blockedByTCC
    case rootMissing
    case symlinkSkipped
    case immutableSkipped
    case tooRecentSkipped
    case tooSmallSkipped
    /// `kind: bundle`: Info.plist has no CFBundleIdentifier, so remainders are not searched.
    case missingBundleIdentifier
}

public struct ScanWarning: Sendable, Codable, Equatable {
    public let ruleID: String
    public let path: String
    public let code: WarningCode

    public init(ruleID: String, path: String, code: WarningCode) {
        self.ruleID = ruleID
        self.path = path
        self.code = code
    }
}

public enum ScanState: String, Sendable, Codable {
    case complete
    case cancelled
}

public struct ScanReport: Sendable {
    public let startedAt: Date
    public let duration: TimeInterval
    public let items: [ScanItem]
    public let warnings: [ScanWarning]
    public let state: ScanState

    public init(
        startedAt: Date,
        duration: TimeInterval,
        items: [ScanItem],
        warnings: [ScanWarning],
        state: ScanState
    ) {
        self.startedAt = startedAt
        self.duration = duration
        self.items = items
        self.warnings = warnings
        self.state = state
    }

    public func items(ruleID: String) -> [ScanItem] {
        items.filter { $0.ruleID == ruleID }
    }
}

public struct ScanProgress: Sendable, Equatable {
    public let ruleID: String
    public let processedItems: Int
    public let bytes: Int64
    /// What is being scanned right now; nil for the rule's final event.
    public let currentPath: String?

    public init(
        ruleID: String,
        processedItems: Int,
        bytes: Int64,
        currentPath: String? = nil
    ) {
        self.ruleID = ruleID
        self.processedItems = processedItems
        self.bytes = bytes
        self.currentPath = currentPath
    }
}

public enum ScanEvent: Sendable {
    case progress(ScanProgress)
    case finished(ScanReport)
}

public typealias Clock = @Sendable () -> Date
