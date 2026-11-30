import Foundation
import Testing
import SweepCore
@testable import SweepUI

@Suite("Sorting")
struct SortOrderTests {
    private func item(_ name: String, bytes: Int64, daysAgo: Double) -> ScanItem {
        ScanItem(
            ruleID: "test",
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            isDirectory: false,
            allocatedBytes: bytes,
            fileCount: 1,
            newestMTime: Date(timeIntervalSince1970: 1_000_000 - daysAgo * 86_400),
            identity: ItemIdentity(device: 1, inode: 1, mode: 0o100644))
    }

    @Test("items: size by default, name, and date")
    func itemSorting() {
        let alpha = item("alpha", bytes: 10, daysAgo: 30)
        let beta = item("beta", bytes: 100, daysAgo: 1)
        let gamma = item("gamma", bytes: 50, daysAgo: 10)
        let items = [alpha, gamma, beta]

        func names(_ order: ItemSortOrder) -> [String] {
            order.sorted(items).map(\.url.lastPathComponent)
        }

        #expect(names(.sizeDescending) == ["beta", "gamma", "alpha"])
        #expect(names(.sizeAscending) == ["alpha", "gamma", "beta"])
        #expect(names(.nameAscending) == ["alpha", "beta", "gamma"])
        #expect(names(.nameDescending) == ["gamma", "beta", "alpha"])
        #expect(names(.dateNewest) == ["beta", "gamma", "alpha"])
        #expect(names(.dateOldest) == ["alpha", "gamma", "beta"])
    }

    @Test("categories: size descending and ascending")
    func categorySorting() {
        let usage = [
            CategoryUsage(category: .system, bytes: 100, itemCount: 2, selectedCount: 1),
            CategoryUsage(category: .applications, bytes: 500, itemCount: 5, selectedCount: 0),
            CategoryUsage(category: .developer, bytes: 50, itemCount: 1, selectedCount: 1),
        ]

        #expect(CategorySortOrder.sizeDescending.sorted(usage).map(\.category)
            == [.applications, .system, .developer])
        #expect(CategorySortOrder.sizeAscending.sorted(usage).map(\.category)
            == [.developer, .system, .applications])
    }
}
