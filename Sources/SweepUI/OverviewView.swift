import SwiftUI
import SweepCore

/// Top-level summary: what is selected across all sections and what will be removed as one batch.
struct OverviewView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sweep.categorySort") private var categorySortRaw =
        CategorySortOrder.sizeDescending.rawValue
    @State private var highlightedCategory: SweepCore.Category?

    private var categorySort: CategorySortOrder {
        CategorySortOrder(rawValue: categorySortRaw) ?? .sizeDescending
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if state.scanReport == nil {
                noScan
            } else if allItems.isEmpty {
                noItems
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if state.scanStale {
                            staleBanner
                        }
                        summary
                        diskUsage
                    }
                    .padding(24)
                    // Filler for the bottom bar: the last row must not slide underneath it.
                    .padding(.bottom, 40)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var staleBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.scanStaleTitle)
                    .font(.callout.weight(.semibold))
                Text(L10n.scanStaleMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L10n.rescan) {
                Task { await state.scan(scope: .all) }
            }
            .disabled(state.isBusy)
        }
        .padding(12)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private var allItems: [ScanItem] {
        state.scanReport?.items ?? []
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.overviewTitle)
                    .font(.largeTitle.bold())
                Text(L10n.overviewSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(state.scanScopeTitle)
                    if let started = state.scanReport?.startedAt {
                        Text("·")
                        Text(L10n.lastScan(started))
                            .foregroundStyle(
                                Date().timeIntervalSince(started) > 86_400
                                    ? Color.orange : Color.secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    Task { await state.scan(scope: .all) }
                } label: {
                    Label(L10n.rescan, systemImage: "arrow.clockwise")
                }
                .disabled(state.isBusy)
                Button(L10n.overviewClean) {
                    state.makePlan()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!state.canClean)
                .help(L10n.overviewClean)
            }
        }
        .padding(24)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 24) {
                statistic(
                    L10n.overviewSelected, state.selection.count, state.selectedBytes,
                    prominent: true)
                Divider().frame(height: 54)
                statistic(
                    L10n.deletion(.trash),
                    state.selectedCount(mode: .trash),
                    state.selectedBytes(mode: .trash),
                    tint: .blue)
                Divider().frame(height: 54)
                statistic(
                    L10n.deletion(.permanent),
                    state.selectedCount(mode: .permanent),
                    state.selectedBytes(mode: .permanent),
                    tint: .red)
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 8) {
                    Text(L10n.overviewSectionCount(state.selectedSectionCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button(L10n.overviewSelectSafe) {
                            state.selectSafeItems()
                        }
                        .disabled(!hasSafeItems || state.hasAllSafeSelected || state.isBusy)
                        Button(L10n.overviewClear) {
                            state.clearSelection()
                        }
                        .disabled(state.selection.isEmpty)
                    }
                }
            }
            if state.selection.isEmpty {
                Label(L10n.overviewEmptyDescription, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var diskUsage: some View {
        let usage = categorySort.sorted(state.categoryUsage)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.diskUsageTitle)
                    .font(.title3.bold())
                categorySortMenu
                Spacer()
                Text(bytes(state.totalScannedBytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            DiskUsageBar(
                usage: usage,
                total: state.totalScannedBytes,
                color: color(for:),
                highlighted: $highlightedCategory,
                reduceMotion: reduceMotion,
                onSelect: { navigate(to: $0) })

            Text(L10n.diskUsageNote)
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                ForEach(usage) { entry in
                    categoryRow(entry)
                    if entry.id != usage.last?.id {
                        Divider()
                    }
                }
            }
        }
    }

    private var categorySortMenu: some View {
        Menu {
            ForEach(CategorySortOrder.allCases) { order in
                Button {
                    categorySortRaw = order.rawValue
                } label: {
                    if order == categorySort {
                        Label(order.title, systemImage: "checkmark")
                    } else {
                        Text(order.title)
                    }
                }
            }
        } label: {
            Label(L10n.sortBy, systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("\(L10n.sortBy): \(categorySort.title)")
        .accessibilityLabel(Text(L10n.sortBy))
    }

    private func categoryRow(_ entry: CategoryUsage) -> some View {
        let fraction = Double(entry.bytes) / Double(max(1, state.totalScannedBytes))
        return Button {
            navigate(to: entry.category)
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(color(for: entry.category))
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.category(entry.category))
                    HStack(spacing: 6) {
                        Text(L10n.itemsCount(entry.itemCount))
                        if entry.selectedCount > 0 {
                            Text("·")
                            Text(L10n.overviewSelectedOfTotal(
                                selected: entry.selectedCount, total: entry.itemCount))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(bytes(entry.bytes))
                        .font(.callout.monospacedDigit())
                        .contentTransition(.numericText())
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(highlightedCategory == entry.category
                    ? color(for: entry.category).opacity(0.12)
                    : Color.clear))
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .snappy) {
                if inside {
                    highlightedCategory = entry.category
                } else if highlightedCategory == entry.category {
                    highlightedCategory = nil
                }
            }
        }
        .accessibilityLabel(Text(
            "\(L10n.category(entry.category)), \(bytes(entry.bytes)), \(fraction.formatted(.percent.precision(.fractionLength(0))))"))
    }

    private func navigate(to category: SweepCore.Category) {
        let candidates = state.rules.filter {
            $0.category == category && !state.items(for: $0).isEmpty
        }
        guard let rule = candidates.max(by: {
            state.totalBytes(for: $0) < state.totalBytes(for: $1)
        }) else { return }
        state.sidebarSelection = .rule(rule.id)
    }

    private func color(for category: SweepCore.Category) -> Color {
        switch category {
        case .applications: return .blue
        case .system: return .teal
        case .developer: return .indigo
        case .files: return .purple
        case .downloads: return .orange
        case .privacy: return .pink
        case .trash: return .gray
        }
    }

    private var noScan: some View {
        ContentUnavailableView {
            Label(L10n.overviewNoScanTitle, systemImage: "magnifyingglass")
        } description: {
            Text(L10n.overviewNoScanDescription)
        } actions: {
            Button(L10n.scanAll) {
                Task { await state.scan(scope: .all) }
            }
            .disabled(state.isBusy)
        }
    }

    private var noItems: some View {
        ContentUnavailableView {
            Label(L10n.overviewNoItemsTitle, systemImage: "checkmark.circle")
        } description: {
            Text(L10n.overviewNoItemsDescription)
        } actions: {
            Button(L10n.scanAll) {
                Task { await state.scan(scope: .all) }
            }
            .disabled(state.isBusy)
        }
    }

    private var hasSafeItems: Bool {
        state.scanReport?.items.contains {
            state.rule(for: $0.ruleID)?.risk == .safe
        } ?? false
    }

    private func statistic(
        _ title: String,
        _ count: Int,
        _ value: Int64,
        prominent: Bool = false,
        tint: Color = .primary
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(L10n.itemsCount(count))
                .font(prominent ? .title2.bold() : .title3)
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy, value: count)
            Text(bytes(value))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

struct DiskUsageBar: View {
    let usage: [CategoryUsage]
    let total: Int64
    let color: (SweepCore.Category) -> Color
    @Binding var highlighted: SweepCore.Category?
    let reduceMotion: Bool
    let onSelect: (SweepCore.Category) -> Void

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 2
            let gaps = spacing * CGFloat(max(0, usage.count - 1))
            let available = max(0, proxy.size.width - gaps)
            HStack(spacing: spacing) {
                ForEach(usage) { entry in
                    let width = segmentWidth(entry, available: available)
                    Button {
                        onSelect(entry.category)
                    } label: {
                        segment(entry, width: width)
                    }
                    .buttonStyle(.plain)
                    .frame(width: width, height: 30)
                    .onHover { inside in
                        withAnimation(reduceMotion ? nil : .snappy) {
                            if inside {
                                highlighted = entry.category
                            } else if highlighted == entry.category {
                                highlighted = nil
                            }
                        }
                    }
                    .help(help(entry))
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
        }
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary))
        .animation(reduceMotion ? nil : .snappy, value: highlighted)
    }

    private func segment(_ entry: CategoryUsage, width: CGFloat) -> some View {
        let fraction = Double(entry.bytes) / Double(max(1, total))
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color(entry.category))
            if width > 140 {
                HStack(spacing: 6) {
                    Text(L10n.category(entry.category))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.28), radius: 1, y: 0.5)
                .padding(.horizontal, 8)
            }
        }
        .frame(width: width, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(
                    .white.opacity(highlighted == entry.category ? 0.9 : 0),
                    lineWidth: 1.5))
        .opacity(highlighted == nil || highlighted == entry.category ? 1 : 0.45)
        .accessibilityLabel(Text(help(entry)))
    }

    private func segmentWidth(_ entry: CategoryUsage, available: CGFloat) -> CGFloat {
        let fraction = Double(entry.bytes) / Double(max(1, total))
        return max(2, available * CGFloat(fraction))
    }

    private func help(_ entry: CategoryUsage) -> String {
        let fraction = Double(entry.bytes) / Double(max(1, total))
        let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
        return "\(L10n.category(entry.category)): \(bytes(entry.bytes)), \(percent)"
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
