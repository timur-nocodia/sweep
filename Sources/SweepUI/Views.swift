import AppKit
import SwiftUI
import SweepCore

public struct RootView: View {
    public init() {}

    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sweep.onboarding.completed") private var onboardingCompleted = false

    public var body: some View {
        Group {
            if onboardingCompleted {
                mainContent
            } else {
                OnboardingView { onboardingCompleted = true }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: onboardingCompleted)
    }

    @ViewBuilder
    private var mainContent: some View {
        Group {
            switch state.phase {
            case .loading:
                ProgressView(L10n.loadingRules)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .catalogFailed(let message):
                CatalogErrorView(message: message)
            case .scanning:
                ScanningScreen()
            case .report:
                ReportView()
            case .undoReport:
                UndoReportView()
            case .planFailed(let message):
                PlanFailedView(message: message)
            default:
                MainView()
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: state.phase)
    }
}

struct MainView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarView()
            } detail: {
                if state.sidebarSelection == .disk {
                    DiskView()
                } else if let rule = state.selectedRule {
                    RuleDetailView(rule: rule)
                        .id(rule.id)
                } else {
                    OverviewView()
                }
            }
            .toolbar { toolbarContent }

            // The status bar is no longer an overlay: it takes up its own height,
            // so the last row of the List/sidebar is not hidden underneath it.
            if state.sidebarSelection != .disk {
                StatusBar()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if state.hasTCCWarnings {
                TCCBanner()
            }
        }
        .sheet(isPresented: Bindable(state).showConfirm) {
            ConfirmSheet()
        }
        .animation(reduceMotion ? nil : .snappy, value: state.phase)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button {
                    Task { await state.scan(scope: .all) }
                } label: {
                    Label(L10n.scanAll, systemImage: "square.stack.3d.up")
                }
                if let rule = state.selectedRule {
                    Divider()
                    Button {
                        Task { await state.scan(scope: .rule(rule.id)) }
                    } label: {
                        Label(
                            L10n.scanRule(L10n.ruleTitle(rule)),
                            systemImage: "doc.text.magnifyingglass")
                    }
                    Button {
                        Task { await state.scan(scope: .category(rule.category)) }
                    } label: {
                        Label(
                            L10n.scanCategory(L10n.category(rule.category)),
                            systemImage: "square.grid.2x2")
                    }
                }
            } label: {
                Label {
                    Text(L10n.scanAll)
                } icon: {
                    Image(systemName: "magnifyingglass")
                        .symbolEffect(
                            .pulse, options: .repeating,
                            isActive: state.phase == .scanning && !reduceMotion)
                }
            } primaryAction: {
                Task { await state.scan(scope: .all) }
            }
            .disabled(state.isBusy || state.sidebarSelection == .disk)
            .help(L10n.scanAll)
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                state.makePlan()
            } label: {
                Label(L10n.clean, systemImage: "trash")
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!state.canClean || state.sidebarSelection == .disk)
            .help(L10n.clean)
        }

        ToolbarItem(placement: .cancellationAction) {
            switch state.phase {
            case .scanning:
                Button(L10n.cancel) { state.cancelScan() }
                    .keyboardShortcut(.cancelAction)
            case .cleaning:
                Button(L10n.cancel) { state.cancelClean() }
                    .keyboardShortcut(.cancelAction)
            default:
                EmptyView()
            }
        }

        ToolbarItem(placement: .automatic) {
            SettingsLink {
                Label(L10n.settings, systemImage: "gear")
            }
            .help(L10n.settings)
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Environment(AppState.self) private var state
    @Namespace private var selectionIndicator

    var body: some View {
        @Bindable var state = state
        List(selection: $state.sidebarSelection) {
            OverviewSidebarRow(
                isSelected: state.sidebarSelection == .overview,
                namespace: selectionIndicator)
                .tag(SidebarItem.overview)

            DiskSidebarRow(
                isSelected: state.sidebarSelection == .disk,
                namespace: selectionIndicator)
                .tag(SidebarItem.disk)

            ForEach(SweepCore.Category.allCases, id: \.self) { category in
                let rules = state.rules.filter { $0.category == category }
                if !rules.isEmpty {
                    Section(L10n.category(category)) {
                        ForEach(rules) { rule in
                            SidebarRow(
                                rule: rule,
                                isSelected: state.sidebarSelection == .rule(rule.id),
                                namespace: selectionIndicator)
                                .tag(SidebarItem.rule(rule.id))
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .contentMargins(.bottom, 40, for: .scrollContent)
        .navigationSplitViewColumnWidth(min: 230, ideal: 270)
    }
}

struct SelectionIndicator: View {
    let isSelected: Bool
    let namespace: Namespace.ID

    var body: some View {
        ZStack {
            if isSelected {
                Capsule()
                    .fill(.tint)
                    .frame(width: 3, height: 16)
                    .matchedGeometryEffect(id: "sidebar-selection", in: namespace)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 3)
    }
}

struct DiskSidebarRow: View {
    let isSelected: Bool
    let namespace: Namespace.ID

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SelectionIndicator(isSelected: isSelected, namespace: namespace)
            Label(L10n.disk, systemImage: "internaldrive")
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

struct OverviewSidebarRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isSelected: Bool
    let namespace: Namespace.ID

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SelectionIndicator(isSelected: isSelected, namespace: namespace)
            VStack(alignment: .leading, spacing: 2) {
                Label(L10n.overview, systemImage: "rectangle.3.group")
                Text(L10n.selectedCount(state.selection.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            if !state.selection.isEmpty {
                Text(ByteCountFormatter.string(
                    fromByteCount: state.selectedBytes, countStyle: .file))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(
            "\(L10n.overview), \(L10n.selectedCount(state.selection.count))"))
    }
}

struct SidebarRow: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let rule: Rule
    let isSelected: Bool
    let namespace: Namespace.ID

    private struct Summary {
        let text: String
        let bytes: String?
        let selected: Int
    }

    var body: some View {
        let summary = summary(for: rule)
        let accessibility = summary.selected > 0
            ? "\(L10n.ruleTitle(rule)), \(summary.text), \(L10n.selectedCount(summary.selected))"
            : "\(L10n.ruleTitle(rule)), \(summary.text)"
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SelectionIndicator(isSelected: isSelected, namespace: namespace)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.ruleTitle(rule))
                    .lineLimit(1)
                Text(summary.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            if summary.selected > 0 {
                Text("\(summary.selected)")
                    .font(.caption2.bold().monospacedDigit())
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.tint.opacity(0.15)))
                    .accessibilityLabel(Text(L10n.selectedCount(summary.selected)))
            }
            if let bytes = summary.bytes {
                Text(bytes)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .snappy, value: bytes)
            } else {
                Text("—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibility))
    }

    private func summary(for rule: Rule) -> Summary {
        if state.isRuleScanned(rule) {
            return Summary(
                text: L10n.itemsCount(state.items(for: rule).count),
                bytes: ByteCountFormatter.string(
                    fromByteCount: state.totalBytes(for: rule), countStyle: .file),
                selected: state.selectedItems(for: rule).count)
        }
        return Summary(text: L10n.notScanned, bytes: nil, selected: 0)
    }
}

// MARK: - Rule detail

struct RuleDetailView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sweep.itemSort") private var itemSortRaw =
        ItemSortOrder.sizeDescending.rawValue
    let rule: Rule

    private var itemSort: ItemSortOrder {
        ItemSortOrder(rawValue: itemSortRaw) ?? .sizeDescending
    }

    var body: some View {
        let items = itemSort.sorted(state.items(for: rule))
        let scanned = state.isRuleScanned(rule)
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if items.isEmpty {
                ContentUnavailableView {
                    Label(
                        scanned ? L10n.emptyRuleTitle : L10n.ruleNotScannedTitle,
                        systemImage: scanned ? "checkmark.circle" : "magnifyingglass")
                } description: {
                    Text(scanned
                        ? L10n.emptyRuleDescription : L10n.ruleNotScannedDescription)
                } actions: {
                    Button(L10n.scanThisSection) {
                        Task { await state.scan(scope: .rule(rule.id)) }
                    }
                    .disabled(state.isBusy)
                    if !scanned {
                        Button(L10n.scanAll) {
                            Task { await state.scan(scope: .all) }
                        }
                        .disabled(state.isBusy)
                    }
                }
            } else if rule.kind == .bundle {
                List {
                    ForEach(bundleGroups(items)) { group in
                        Section {
                            ForEach(group.items) { item in row(item) }
                        } header: {
                            Text(group.title)
                        }
                    }
                }
                .listStyle(.inset)
                .contentMargins(.bottom, 40, for: .scrollContent)
            } else {
                List(items) { item in row(item) }
                    .listStyle(.inset)
                    .contentMargins(.bottom, 40, for: .scrollContent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    state.sidebarSelection = .overview
                } label: {
                    Label(L10n.overview, systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                .help(L10n.overview)
                Text("›")
                    .foregroundStyle(.tertiary)
                Text(L10n.category(rule.category))
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            Text(L10n.ruleTitle(rule))
                .font(.title2.bold())
            HStack(spacing: 12) {
                Label(
                    L10n.risk(rule.risk),
                    systemImage: rule.risk == .safe ? "checkmark.seal" : "exclamationmark.triangle")
                    .foregroundStyle(rule.risk == .safe ? Color.secondary : Color.orange)
                Text(L10n.deletion(rule.deletion))
                    .foregroundStyle(rule.deletion == .trash ? Color.blue : Color.red)
                if rule.minAgeDays > 0 {
                    Text(L10n.olderThan(days: rule.minAgeDays))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                itemSortMenu
            }
            .font(.callout)
            if rule.kind == .bundle {
                Text(L10n.bundleHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if rule.kind == .privacy {
                Text(L10n.privacyHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if rule.kind == .largeFiles {
                Text(L10n.largeFilesHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if rule.id == "dev-caches" {
                Text(L10n.devCachesHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private var itemSortMenu: some View {
        Menu {
            ForEach(ItemSortOrder.allCases) { order in
                Button {
                    itemSortRaw = order.rawValue
                } label: {
                    if order == itemSort {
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
        .help("\(L10n.sortBy): \(itemSort.title)")
        .accessibilityLabel(Text(L10n.sortBy))
    }

    private func row(_ item: ScanItem) -> some View {
        let allowed = state.canDelete(item)
        let name = displayName(item)
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { state.isSelected(item) },
                set: { _ in state.toggle(item) }))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(!allowed)
            .accessibilityLabel(Text(L10n.selectItem(name)))

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if rule.kind == .bundle {
                    Text(item.isApplicationBundle ? L10n.bundleApp : L10n.bundleLeftover)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if !allowed {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .help(L10n.lockHelp)
                    .accessibilityLabel(Text(L10n.lockHelp))
            }
            Text(L10n.filesCount(item.fileCount))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(ByteCountFormatter.string(fromByteCount: item.allocatedBytes, countStyle: .file))
                .font(.callout.monospacedDigit())
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy, value: item.allocatedBytes)
        }
        .padding(.vertical, 3)
        .revealOnHover(item.url)
        .contextMenu {
            Button(L10n.diskReveal) {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }

    private func displayName(_ item: ScanItem) -> String {
        guard rule.kind == .bundle || rule.kind == .privacy || rule.id == "dev-caches",
              !item.isApplicationBundle else {
            return item.url.lastPathComponent
        }
        return (item.url.path as NSString).abbreviatingWithTildeInPath
    }

    private struct BundleGroup: Identifiable {
        let id: String
        let title: String
        let items: [ScanItem]
        let bytes: Int64
        let newestMTime: Date
    }

    private func bundleGroups(_ items: [ScanItem]) -> [BundleGroup] {
        Dictionary(grouping: items) { $0.bundleIdentifier ?? $0.url.path }
            .map { identifier, groupItems in
                let app = groupItems.first(where: \.isApplicationBundle)
                let title = app.map { $0.url.deletingPathExtension().lastPathComponent }
                    ?? identifier
                let sorted = groupItems.sorted {
                    if $0.isApplicationBundle != $1.isApplicationBundle {
                        return $0.isApplicationBundle
                    }
                    return itemSort.precedes($0, $1)
                }
                return BundleGroup(
                    id: identifier,
                    title: title,
                    items: sorted,
                    bytes: groupItems.reduce(0) { $0 + $1.allocatedBytes },
                    newestMTime: groupItems.map(\.newestMTime).max() ?? .distantPast)
            }
            .sorted(by: bundleGroupPrecedes)
    }

    private func bundleGroupPrecedes(_ lhs: BundleGroup, _ rhs: BundleGroup) -> Bool {
        switch itemSort {
        case .sizeDescending:
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
        case .sizeAscending:
            if lhs.bytes != rhs.bytes { return lhs.bytes < rhs.bytes }
        case .nameAscending:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
        case .nameDescending:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedDescending }
        case .dateNewest:
            if lhs.newestMTime != rhs.newestMTime {
                return lhs.newestMTime > rhs.newestMTime
            }
        case .dateOldest:
            if lhs.newestMTime != rhs.newestMTime {
                return lhs.newestMTime < rhs.newestMTime
            }
        }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}

// MARK: - Scan progress

struct SegmentedScanBar: View {
    let steps: [ScanStep]
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(steps) { step in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(fill(for: step.state))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 10)
        .animation(reduceMotion ? nil : .snappy, value: steps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L10n.scanScreenTitle))
        .accessibilityValue(Text(L10n.scanSectionsProgress(
            completed: steps.filter { $0.state == .finished }.count,
            total: steps.count)))
    }

    private func fill(for state: ScanStep.State) -> Color {
        switch state {
        case .finished: return .green
        case .scanning: return .blue
        case .pending: return .secondary.opacity(0.18)
        }
    }
}

struct ScanningScreen: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                overview
                if let current = state.scanCurrentStep {
                    currentSection(current)
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.scanBetweenSections)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(24)
            Divider()
            sectionsTable
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(.tint.opacity(0.12))
                    .frame(width: 52, height: 52)
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .symbolEffect(
                        .pulse, options: .repeating, isActive: !reduceMotion)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.scanScreenTitle)
                    .font(.largeTitle.bold())
                Text(state.scanScopeTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let started = state.scanStartedAt {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L10n.scanElapsed)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(started, style: .timer)
                        .font(.title3.monospacedDigit())
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.scanSectionsProgress(
                    completed: state.scanFinishedRules,
                    total: state.scanSteps.count))
                    .font(.headline)
                Spacer()
                Text("\(L10n.scanTotal): \(bytes(state.scanTotalBytes))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            SegmentedScanBar(steps: state.scanSteps, reduceMotion: reduceMotion)
            HStack(spacing: 14) {
                legend(.green, L10n.stageFinished)
                legend(.blue, L10n.stageScanning)
                legend(.secondary.opacity(0.3), L10n.queued)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func currentSection(_ step: ScanStep) -> some View {
        GroupBox {
            HStack(alignment: .center, spacing: 14) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(step.title)
                            .font(.headline)
                        Text(L10n.stageScanning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let path = step.currentPath {
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    } else {
                        Text(L10n.scanning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L10n.itemsCount(step.items))
                        .font(.callout.monospacedDigit())
                        .contentTransition(.numericText())
                    Text(bytes(step.bytes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Text(L10n.currentSection)
        }
    }

    private var sectionsTable: some View {
        Table(state.scanSteps) {
            TableColumn(L10n.columnSection) { step in
                HStack(spacing: 8) {
                    statusIcon(step.state)
                        .frame(width: 16)
                    Text(step.title)
                        .fontWeight(step.state == .scanning ? .semibold : .regular)
                        .foregroundStyle(
                            step.state == .scanning ? Color.blue : Color.primary)
                }
            }
            TableColumn(L10n.columnStage) { step in
                Text(stageText(step.state))
                    .foregroundStyle(stageColor(step.state))
            }
            .width(min: 100, ideal: 130)
            TableColumn(L10n.columnItems) { step in
                Text(step.state == .pending ? "—" : L10n.itemsCount(step.items))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .width(min: 80, ideal: 100)
            TableColumn(L10n.columnSize) { step in
                Text(step.state == .pending ? "—" : bytes(step.bytes))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .width(min: 90, ideal: 110)
        }
        .tableStyle(.inset)
        .frame(minHeight: 180, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .snappy, value: state.scanSteps)
    }

    private var footer: some View {
        HStack(alignment: .center) {
            Text(L10n.scanCancelHint)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                state.cancelScan()
            } label: {
                Label(L10n.cancel, systemImage: "xmark.circle")
            }
            .keyboardShortcut(.cancelAction)
            .controlSize(.large)
        }
        .padding(24)
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
        }
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func stageText(_ stage: ScanStep.State) -> String {
        switch stage {
        case .pending: return L10n.queued
        case .scanning: return L10n.stageScanning
        case .finished: return L10n.stageFinished
        }
    }

    private func stageColor(_ stage: ScanStep.State) -> Color {
        switch stage {
        case .pending: return .secondary
        case .scanning: return .blue
        case .finished: return .green
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: ScanStep.State) -> some View {
        switch status {
        case .finished:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .scanning:
            ProgressView().controlSize(.mini)
        case .pending:
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Confirmation

struct ConfirmSheet: View {
    @Environment(AppState.self) private var state

    private struct SectionSummary: Identifiable {
        let id: String
        let title: String
        let count: Int
        let bytes: Int64
        let mode: DeletionMode
    }

    private var sections: [SectionSummary] {
        state.rules.compactMap { rule in
            let items = state.selectedItems(for: rule)
            guard !items.isEmpty else { return nil }
            return SectionSummary(
                id: rule.id,
                title: L10n.ruleTitle(rule),
                count: items.count,
                bytes: items.reduce(0) { $0 + $1.allocatedBytes },
                mode: rule.deletion)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.confirmTitle)
                .font(.title3.bold())

            VStack(alignment: .leading, spacing: 6) {
                let trashCount = state.selectedCount(mode: .trash)
                let permanentCount = state.selectedCount(mode: .permanent)
                if trashCount > 0 {
                    Text(L10n.confirmTrashCount(trashCount))
                        .foregroundStyle(.blue)
                }
                if permanentCount > 0 {
                    Text(L10n.confirmPermanentCount(permanentCount))
                        .foregroundStyle(.red)
                }
                Text(ByteCountFormatter.string(
                    fromByteCount: state.selectedBytes, countStyle: .file))
                    .font(.title2.monospacedDigit())
                    .contentTransition(.numericText())
                Text(L10n.confirmTrashNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !sections.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.confirmSections)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(sections) { section in
                                HStack(spacing: 8) {
                                    Text(section.title)
                                        .lineLimit(1)
                                    Text(L10n.deletion(section.mode))
                                        .font(.caption2)
                                        .foregroundStyle(section.mode == .permanent
                                            ? Color.red : Color.blue)
                                    Spacer(minLength: 8)
                                    Text(L10n.itemsCount(section.count))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Text(ByteCountFormatter.string(
                                        fromByteCount: section.bytes, countStyle: .file))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                .font(.callout)
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                }
            }

            if state.hasPermanentSelection {
                Toggle(
                    L10n.confirmPermanentToggle,
                    isOn: Bindable(state).allowPermanent)
            }

            HStack {
                Button(L10n.cancel) { Bindable(state).wrappedValue.showConfirm = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.confirmCleanButton) {
                    Bindable(state).wrappedValue.showConfirm = false
                    Task { await state.clean() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(state.hasPermanentSelection && !state.allowPermanent)
            }
        }
        .padding(24)
        .frame(width: 460)
        .presentationBackground(.regularMaterial)
    }
}

// MARK: - Report

struct ReportView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.reportTitle, systemImage: "checkmark.circle.fill")
                .font(.title2.bold())
                .padding(.horizontal, 16)
                .padding(.top, 16)

            if state.cleanReports.isEmpty {
                ContentUnavailableView(
                    L10n.reportEmptyTitle,
                    systemImage: "doc.text",
                    description: Text(L10n.reportEmptyDescription))
            } else {
                List {
                    ForEach(state.cleanReports, id: \.runID) { report in
                        reportCard(report)
                    }
                }
                .listStyle(.inset)
                .contentMargins(.bottom, 16, for: .scrollContent)
                Text(L10n.reportAPFSClones)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }

            HStack {
                Spacer()
                Button(L10n.done) { state.showResults() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func reportCard(_ report: CleanReport) -> some View {
        let title = state.rule(for: report.ruleID).map(L10n.ruleTitle) ?? report.ruleID
        let bytes = report.mode == .trash ? report.trashedBytes : report.deletedBytes
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(report.mode == .trash ? L10n.reportTrashed : L10n.reportPermanent)
                    .font(.caption)
                    .foregroundStyle(report.mode == .trash ? Color.blue : Color.red)
            }
            HStack(spacing: 6) {
                Text(L10n.reportSucceeded(report.succeeded.count))
                Text("·")
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                    .contentTransition(.numericText())
            }
            .font(.callout)
            if report.journalDegraded {
                Text(L10n.reportJournalDegraded)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let reason = report.abortedReason {
                Text(reason == "browserRunning"
                     ? L10n.reportBrowserRunning
                     : L10n.reportAborted(reason))
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            ForEach(report.failures, id: \.path) { failure in
                Text("\(failure.path) — \(L10n.failureReason(failure.reason))")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            if report.mode == .trash && !report.succeeded.isEmpty {
                Button(L10n.restore) {
                    Task { await state.undo(runID: report.runID) }
                }
                .disabled(state.phase == .undoing)
            }
        }
        .padding(.vertical, 4)
    }
}

struct UndoReportView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.undoTitle)
                .font(.title2.bold())
                .padding(.horizontal, 16)
                .padding(.top, 16)
            if let report = state.undoReport {
                List {
                    section(L10n.undoRestored, report.restored)
                    section(L10n.undoConflicts, report.conflicts)
                    section(L10n.undoMissing, report.missingInTrash)
                    section(L10n.undoPermanent, report.permanent)
                    section(L10n.undoUncertain, report.uncertain)
                }
                .listStyle(.inset)
                .contentMargins(.bottom, 16, for: .scrollContent)
                if report.damagedLines > 0 {
                    Text(L10n.undoDamaged(report.damagedLines))
                        .font(.callout)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                }
            }
            HStack {
                Spacer()
                Button(L10n.back) { state.showReport() }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func section(_ title: String, _ urls: [URL]) -> some View {
        if !urls.isEmpty {
            Section(title) {
                ForEach(urls, id: \.path) { url in
                    Text(url.path)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

// MARK: - Errors

struct CatalogErrorView: View {
    let message: String
    private let paths = AppPaths.live()

    var body: some View {
        ContentUnavailableView {
            Label(L10n.catalogFailedTitle, systemImage: "exclamationmark.triangle")
        } description: {
            VStack(spacing: 6) {
                Text(message)
                    .multilineTextAlignment(.center)
                Text(L10n.catalogFailedDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } actions: {
            Button(L10n.showInFinder) {
                NSWorkspace.shared.activateFileViewerSelecting([paths.support])
            }
            Button(L10n.openRulesFolder) {
                NSWorkspace.shared.open(paths.support)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PlanFailedView: View {
    @Environment(AppState.self) private var state
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(L10n.planFailedTitle, systemImage: "questionmark.circle")
        } description: {
            Text(message)
        } actions: {
            Button(L10n.back) { state.showResults() }
                .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Status bar and access

struct StatusBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 10) {
            if state.phase == .scanning {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(Text(L10n.scanning))
            } else if state.phase == .cleaning, let fraction = state.progressFraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .frame(width: 140)
                    .accessibilityLabel(Text(L10n.cleaning))
                    .accessibilityValue(Text(state.progressText))
            }

            Text(statusText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .contentTransition(.numericText())

            if !state.selection.isEmpty {
                modeChip(.trash)
                modeChip(.permanent)
            }

            Spacer(minLength: 8)

            if state.scanReport != nil
                || state.phase == .scanning
                || state.phase == .cleaning {
                Text(state.scanScopeTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder
    private func modeChip(_ mode: DeletionMode) -> some View {
        let count = state.selectedCount(mode: mode)
        if count > 0 {
            let tint: Color = mode == .trash ? .blue : .red
            let bytes = ByteCountFormatter.string(
                fromByteCount: state.selectedBytes(mode: mode), countStyle: .file)
            HStack(spacing: 4) {
                Image(systemName: mode == .trash ? "trash" : "trash.slash")
                Text("\(count) · \(bytes)")
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.12)))
            .help(L10n.deletion(mode))
            .accessibilityLabel(Text(
                "\(L10n.deletion(mode)): \(L10n.itemsCount(count)), \(bytes)"))
            .contentTransition(.numericText())
        }
    }

    private var statusText: String {
        switch state.phase {
        case .scanning, .cleaning:
            return state.progressText
        case .results:
            return L10n.selectedCount(state.selection.count)
        case .idle:
            return state.progressText.isEmpty ? L10n.ready : state.progressText
        default:
            return state.progressText
        }
    }
}

struct TCCBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.orange)
            Text(L10n.tccBannerTitle)
                .font(.callout)
            Spacer()
            Button(L10n.tccBannerAction) {
                if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.link)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) { Divider() }
    }
}
