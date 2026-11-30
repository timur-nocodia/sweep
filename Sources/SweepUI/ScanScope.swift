import Foundation
import SweepCore

/// What to scan: everything, the selected section, or a category from the sidebar.
public enum ScanScope: Codable, Equatable, Sendable {
    case all
    case rule(String)
    case category(SweepCore.Category)
}

/// One section in the live scan log.
public struct ScanStep: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case pending
        case scanning
        case finished
    }

    public let id: String
    public let title: String
    public var items: Int
    public var bytes: Int64
    public var currentPath: String?
    public var state: State

    public init(
        id: String,
        title: String,
        items: Int = 0,
        bytes: Int64 = 0,
        currentPath: String? = nil,
        state: State = .pending
    ) {
        self.id = id
        self.title = title
        self.items = items
        self.bytes = bytes
        self.currentPath = currentPath
        self.state = state
    }
}
