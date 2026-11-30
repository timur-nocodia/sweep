import Foundation
import SweepCore

/// Order of items in a section list. By default, the largest come first.
enum ItemSortOrder: String, CaseIterable, Identifiable, Sendable {
    case sizeDescending
    case sizeAscending
    case nameAscending
    case nameDescending
    case dateNewest
    case dateOldest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sizeDescending: return L10n.sortSizeDescending
        case .sizeAscending: return L10n.sortSizeAscending
        case .nameAscending: return L10n.sortNameAscending
        case .nameDescending: return L10n.sortNameDescending
        case .dateNewest: return L10n.sortDateNewest
        case .dateOldest: return L10n.sortDateOldest
        }
    }

    func sorted(_ items: [ScanItem]) -> [ScanItem] {
        items.sorted(by: precedes)
    }

    func precedes(_ lhs: ScanItem, _ rhs: ScanItem) -> Bool {
        switch self {
        case .sizeDescending:
            if lhs.allocatedBytes != rhs.allocatedBytes {
                return lhs.allocatedBytes > rhs.allocatedBytes
            }
        case .sizeAscending:
            if lhs.allocatedBytes != rhs.allocatedBytes {
                return lhs.allocatedBytes < rhs.allocatedBytes
            }
        case .nameAscending:
            let order = lhs.url.lastPathComponent.localizedStandardCompare(
                rhs.url.lastPathComponent)
            if order != .orderedSame {
                return order == .orderedAscending
            }
        case .nameDescending:
            let order = lhs.url.lastPathComponent.localizedStandardCompare(
                rhs.url.lastPathComponent)
            if order != .orderedSame {
                return order == .orderedDescending
            }
        case .dateNewest:
            if lhs.newestMTime != rhs.newestMTime {
                return lhs.newestMTime > rhs.newestMTime
            }
        case .dateOldest:
            if lhs.newestMTime != rhs.newestMTime {
                return lhs.newestMTime < rhs.newestMTime
            }
        }
        return lhs.url.path < rhs.url.path
    }
}

/// Order of categories in the "Found by scan" bar.
enum CategorySortOrder: String, CaseIterable, Identifiable, Sendable {
    case sizeDescending
    case sizeAscending
    case nameAscending
    case nameDescending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sizeDescending: return L10n.sortSizeDescending
        case .sizeAscending: return L10n.sortSizeAscending
        case .nameAscending: return L10n.sortNameAscending
        case .nameDescending: return L10n.sortNameDescending
        }
    }

    func sorted(_ usage: [CategoryUsage]) -> [CategoryUsage] {
        usage.sorted { lhs, rhs in
            switch self {
            case .sizeDescending:
                if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            case .sizeAscending:
                if lhs.bytes != rhs.bytes { return lhs.bytes < rhs.bytes }
            case .nameAscending:
                let order = L10n.category(lhs.category).localizedStandardCompare(
                    L10n.category(rhs.category))
                if order != .orderedSame { return order == .orderedAscending }
            case .nameDescending:
                let order = L10n.category(lhs.category).localizedStandardCompare(
                    L10n.category(rhs.category))
                if order != .orderedSame { return order == .orderedDescending }
            }
            return lhs.category.rawValue < rhs.category.rawValue
        }
    }
}
