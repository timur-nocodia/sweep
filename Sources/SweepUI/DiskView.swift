import AppKit
import Observation
import Quartz
import SwiftUI
import SweepCore

// MARK: - Quick Look

final class QuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate, @unchecked Sendable {
    static let shared = QuickLookController()
    private var urls: [URL] = []

    func show(_ urls: [URL]) {
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        self.urls = urls
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard urls.indices.contains(index) else { return nil }
        return urls[index] as NSURL
    }
}

// MARK: - Disk

struct DiskView: View {
    @Environment(AppState.self) private var state
    @State private var tab: DiskTab = .explorer
    @State private var disk: DiskModel?
    @State private var dev: DevModel?
    @State private var cleanup: SpaceCleanupModel?
    @State private var setupError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(L10n.disk)
                    .font(.largeTitle.bold())
                Spacer()
                Picker("", selection: $tab) {
                    Text(L10n.diskExplorer).tag(DiskTab.explorer)
                    Text(L10n.diskDev).tag(DiskTab.dev)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            Divider()

            if let setupError {
                ContentUnavailableView(
                    L10n.spaceFailed,
                    systemImage: "exclamationmark.triangle",
                    description: Text(setupError))
            } else if let disk, let dev, let cleanup {
                switch tab {
                case .explorer:
                    DiskExplorerContent(disk: disk, cleanup: cleanup, state: state)
                case .dev:
                    DevView(dev: dev, cleanup: cleanup)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { setupIfNeeded() }
        .onDisappear {
            disk?.cancel()
            dev?.cancel()
        }
        .sheet(isPresented: Binding(
            get: { cleanup?.state == .confirming },
            set: { showing in
                if !showing, cleanup?.state == .confirming {
                    cleanup?.cancel()
                }
            })) {
            if let cleanup {
                SpaceConfirmSheet(cleanup: cleanup)
            }
        }
    }

    private func setupIfNeeded() {
        guard disk == nil else { return }
        guard let dependencies = state.spaceCleanupDependencies else {
            setupError = L10n.spaceFailed
            return
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cleanup = SpaceCleanupModel(dependencies: dependencies)
        let disk = DiskModel(
            root: home,
            scanner: SystemDiskLevelScanner(),
            cleanup: cleanup)
        let devScanner = SystemDevScanner(
            home: home,
            git: SystemGitRunner(),
            docker: SystemDockerContextProbe(),
            process: SystemProcessRunner(),
            executables: SystemExecutableLocator())
        let dev = DevModel(
            roots: DevRoots.defaults(home: home),
            scanner: devScanner,
            cleanup: cleanup)
        cleanup.onCleaned = { paths in
            state.dropItems(paths: paths)
            disk.refresh()
            dev.refreshAfterCleanup(paths: paths)
        }
        cleanup.onRestored = {
            state.markScanStale()
            disk.refresh()
            dev.refreshAfterCleanup(paths: [])
        }
        self.cleanup = cleanup
        self.disk = disk
        self.dev = dev
        disk.start()
    }
}

private enum DiskTab: Hashable {
    case explorer
    case dev
}

// MARK: - Explorer

private struct DiskExplorerContent: View {
    @Bindable var disk: DiskModel
    let cleanup: SpaceCleanupModel
    let state: AppState

    private var totalBytes: Int64 {
        disk.entries.reduce(0) { $0 + $1.allocatedBytes }
    }

    private var breadcrumb: [(title: String, url: URL)] {
        let rootPath = PathUtils.normalize(disk.root.path)
        let currentPath = PathUtils.normalize(disk.current.path)
        var result: [(String, URL)] = [
            (rootPath == PathUtils.normalize(FileManager.default.homeDirectoryForCurrentUser.path)
                ? "~" : disk.root.lastPathComponent, disk.root)
        ]
        guard PathUtils.isInside(currentPath, rootPath) else { return result }
        let suffix = String(currentPath.dropFirst(rootPath.count))
        var path = rootPath
        for component in suffix.split(separator: "/").map(String.init) {
            path += "/" + component
            result.append((component, URL(fileURLWithPath: path)))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            if disk.isSelectionOutsideHome {
                Text(L10n.diskOutsideHome)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
            } else if disk.selectedEntries.contains(where: \.isDirectory) {
                Text(L10n.diskFoldersNotDeletable)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
            }
            Divider()
            if disk.state == .scanning {
                progressBar
                Divider()
            }
            breadcrumbBar
            Divider()
            content
            if cleanup.state == .done, let report = cleanup.report {
                Divider()
                resultBanner(report)
            } else if case .failed(let detail) = cleanup.state {
                Divider()
                failureBanner(detail)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button {
                chooseFolder()
            } label: {
                Label(L10n.chooseFolder, systemImage: "folder")
            }
            Button(L10n.homeFolder) {
                disk.scan(root: FileManager.default.homeDirectoryForCurrentUser)
            }
            Button(L10n.refresh) { disk.refresh() }
                .disabled(disk.state == .scanning)
            Spacer()
            if disk.state == .scanning {
                Button(L10n.cancel) { disk.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
            Button {
                let selected = disk.selectedEntries.filter { !$0.isDirectory }
                guard !selected.isEmpty else { return }
                QuickLookController.shared.show(selected.map(\.url))
            } label: {
                Label(L10n.diskQuickLook, systemImage: "eye")
            }
            .disabled(disk.selectedEntries.isEmpty)
            Button {
                revealSelection()
            } label: {
                Label(L10n.diskReveal, systemImage: "folder")
            }
            .disabled(disk.selection.isEmpty)
            Button {
                guard disk.canCleanSelection else { return }
                cleanup.prepare(
                    items: disk.cleanupItems(),
                    title: L10n.spaceConfirmTitle)
            } label: {
                Label(L10n.diskMoveToTrash, systemImage: "trash")
            }
            .disabled(!disk.canCleanSelection)
            .keyboardShortcut(.delete, modifiers: .command)
            .help(disk.isSelectionOutsideHome
                ? L10n.diskOutsideHome
                : (disk.selectedEntries.contains(where: \.isDirectory)
                    ? L10n.diskFoldersNotDeletable : L10n.diskMoveToTrash))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(disk.progress.map {
                    L10n.diskScanProgress(path: $0.currentPath ?? disk.currentPath, processed: $0.processed)
                } ?? L10n.diskScanning)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive")
                    .foregroundStyle(.secondary)
                ForEach(Array(breadcrumb.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button(item.title) {
                        disk.navigate(to: item.url)
                    }
                    .buttonStyle(.plain)
                    .fontWeight(index == breadcrumb.count - 1 ? .semibold : .regular)
                    .foregroundStyle(index == breadcrumb.count - 1 ? .primary : .secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .frame(height: 34)
    }

    @ViewBuilder
    private var content: some View {
        if case .failed(let detail) = disk.state {
            ContentUnavailableView(
                L10n.spaceFailed,
                systemImage: "exclamationmark.triangle",
                description: Text(detail))
                .frame(maxHeight: .infinity)
        } else if disk.entries.isEmpty {
            ContentUnavailableView {
                Label(L10n.diskEmptyTitle, systemImage: "folder")
            } description: {
                Text(disk.state == .scanning ? L10n.diskScanning : L10n.diskEmptyMessage)
            } actions: {
                if disk.state != .scanning {
                    Button(L10n.scanHomeFolder) {
                        disk.scan(root: FileManager.default.homeDirectoryForCurrentUser)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            List(selection: $disk.selection) {
                ForEach(disk.entries) { entry in
                    DiskRow(entry: entry, total: totalBytes)
                        .tag(entry.id)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            if entry.isDirectory {
                                disk.drill(into: entry)
                            } else {
                                NSWorkspace.shared.open(entry.url)
                            }
                        }
                        .contextMenu {
                            Button(L10n.diskOpen) {
                                if entry.isDirectory {
                                    disk.drill(into: entry)
                                } else {
                                    NSWorkspace.shared.open(entry.url)
                                }
                            }
                            Button(L10n.diskQuickLook) {
                                QuickLookController.shared.show([entry.url])
                            }
                            Button(L10n.diskReveal) {
                                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                            }
                            Divider()
                            Button(L10n.diskMoveToTrash) {
                                disk.selection = [entry.id]
                                guard disk.canCleanSelection else { return }
                                cleanup.prepare(
                                    items: disk.cleanupItems(),
                                    title: L10n.spaceConfirmTitle)
                            }
                            .disabled(entry.isDirectory)
                        }
                }
            }
            .listStyle(.inset)
            .contentMargins(.bottom, 24, for: .scrollContent)
        }
    }

    private func resultBanner(_ report: CleanReport) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(L10n.spaceDoneSummary(
                count: report.succeeded.count,
                bytes: ByteCountFormatter.string(
                    fromByteCount: report.trashedBytes + report.deletedBytes,
                    countStyle: .file)))
            Spacer()
            Button(L10n.undoTitle) {
                Task { await cleanup.undo() }
            }
            .disabled(cleanup.undoReport != nil)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private func failureBanner(_ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(L10n.spaceFailed)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button(L10n.cancel) { cleanup.cancel() }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.chooseFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        disk.scan(root: url)
    }

    private func revealSelection() {
        let urls = disk.selectedEntries.map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

private struct DiskRow: View {
    let entry: DiskEntry
    let total: Int64

    private var share: Double {
        guard total > 0 else { return 0 }
        return Double(entry.allocatedBytes) / Double(total)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if entry.isDirectory {
                    Text(L10n.filesCount(entry.fileCount))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Text(ByteCountFormatter.string(
                fromByteCount: entry.allocatedBytes, countStyle: .file))
                .font(.callout.monospacedDigit())
            Text(share, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
            if entry.permissionDenied {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help(L10n.diskNoAccess)
            }
            if entry.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .help(entry.url.path)
        .revealOnHover(entry.url)
    }
}

// MARK: - Confirmation

private struct SpaceConfirmSheet: View {
    let cleanup: SpaceCleanupModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(cleanup.title)
                .font(.title2.bold())
            Text(L10n.spaceSelectedSummary(
                count: cleanup.items.count,
                bytes: ByteCountFormatter.string(
                    fromByteCount: cleanup.selectedBytes, countStyle: .file)))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(cleanup.items) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: item.isDirectory ? "folder" : "doc")
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.url.path)
                                    .font(.callout)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                Text(ByteCountFormatter.string(
                                    fromByteCount: item.allocatedBytes,
                                    countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 260)

            if !cleanup.denied.isEmpty {
                GroupBox(L10n.spaceDeniedTitle) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.spaceDeniedHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(Array(cleanup.denied.enumerated()), id: \.offset) { _, item in
                            Text("\(item.path) — \(reasonTitle(item.reason))")
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if cleanup.items.contains(where: {
                if case .worktree = $0.context { return true }
                return false
            }) {
                Text(L10n.spaceWorktreeWarning)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if cleanup.items.contains(where: { $0.warnings.contains(.worktreeDirty) }) {
                Text(L10n.devRecDirty)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
            }
            if cleanup.items.contains(where: { $0.warnings.contains(.worktreeUnmerged) }) {
                Text(L10n.devRecUnmerged)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
            }
            if cleanup.items.contains(where: { $0.warnings.contains(.worktreeDetached) }) {
                Text(L10n.devRecDetached)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if cleanup.items.contains(where: { $0.warnings.contains(.worktreeActive) }) {
                Text(L10n.devRecActive)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if cleanup.items.contains(where: {
                $0.warnings.contains(.containerCache)
            }) {
                Text(L10n.spaceContainerCacheWarning)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Text(L10n.spaceConfirmUndo)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.cancel) { cleanup.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.spaceConfirmButton) {
                    Task {
                        await cleanup.clean()
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
    }

    private func reasonTitle(_ reason: SpaceDenialReason) -> String {
        L10n.spaceDenialReason(reason)
    }
}
