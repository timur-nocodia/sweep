import AppKit
import SwiftUI
import SweepCore

struct DevView: View {
    let dev: DevModel
    let cleanup: SpaceCleanupModel
    @State private var prune: PruneModel?

    private var runtimes: [DevFinding] {
        dev.findings.filter {
            if case .runtime = $0.kind { return true }
            return false
        }
    }

    private var containers: [DevFinding] {
        dev.findings.filter {
            if case .appContainer = $0.kind { return true }
            return false
        }
    }

    private var worktrees: [DevFinding] {
        dev.findings.filter {
            if case .worktree = $0.kind { return true }
            return false
        }
    }

    private var selectableCount: Int {
        dev.findings.filter(dev.canSelect).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            if dev.state == .scanning {
                progressBar
                Divider()
            }
            if !dev.issues.isEmpty {
                issuesBanner
                Divider()
            }
            content
            if cleanup.state == .done, let report = cleanup.report {
                Divider()
                undoBanner(report)
            } else if case .failed(let detail) = cleanup.state {
                Divider()
                Text("\(L10n.spaceFailed): \(detail)")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
            }
        }
        .task { dev.scanIfNeeded() }
        .onDisappear { dev.cancel() }
        .onChange(of: dev.needsRefresh) { _, needs in
            if needs, dev.state != .scanning {
                dev.scan()
            }
        }
        .sheet(isPresented: Binding(
            get: { prune != nil },
            set: { if !$0 { prune = nil } })) {
            if let prune {
                PruneSheet(prune: prune, onFinished: {
                    dev.scan()
                    self.prune = nil
                })
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button(L10n.refresh) { dev.scan() }
                .disabled(dev.state == .scanning)
            if dev.state == .scanning {
                Button(L10n.cancel) { dev.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
            Divider().frame(height: 18)
            Button(L10n.devSelectAll) { dev.selectAll() }
                .disabled(selectableCount == 0)
            Button(L10n.devClearSelection) { dev.clearSelection() }
                .disabled(dev.selection.isEmpty)
            Spacer()
            if !dev.selection.isEmpty {
                Text(L10n.devSelectedSummary(
                    count: dev.selection.count,
                    bytes: ByteCountFormatter.string(
                        fromByteCount: dev.selectedBytes, countStyle: .file)))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button {
                cleanup.prepare(items: dev.cleanupItems(), title: L10n.spaceConfirmTitle)
            } label: {
                Label(L10n.devMoveSelected, systemImage: "trash")
            }
            .disabled(dev.cleanupItems().isEmpty)
            .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private var progressBar: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(progressTitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    private var progressTitle: String {
        guard let progress = dev.progress else { return L10n.diskScanning }
        let phase: String
        switch progress.phase {
        case .runtimes: phase = L10n.devRuntimes
        case .appContainers: phase = L10n.devContainers
        case .worktrees: phase = L10n.devWorktrees
        }
        if let path = progress.path {
            return "\(phase) · \(path)"
        }
        return "\(phase) · \(L10n.diskItemsSummary(items: progress.found, bytes: ""))"
    }

    private var issuesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L10n.devIssues, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
            ForEach(dev.issues) { issue in
                Text(issueTitle(issue))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(L10n.devPermissionHint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    private var content: some View {
        Group {
            if case .failed(let detail) = dev.state {
                ContentUnavailableView(
                    L10n.spaceFailed,
                    systemImage: "exclamationmark.triangle",
                    description: Text(detail))
            } else {
                contentScroll
            }
        }
    }

    private var contentScroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                section(
                    title: L10n.devRuntimes,
                    empty: nil,
                    findings: runtimes) { finding in
                        runtimeRow(finding)
                    }
                section(
                    title: L10n.devContainers,
                    empty: containers.isEmpty ? L10n.devNoContainers : nil,
                    findings: containers) { finding in
                        containerRow(finding)
                    }
                section(
                    title: L10n.devWorktrees,
                    empty: worktrees.isEmpty ? L10n.devNoWorktrees : nil,
                    findings: worktrees) { finding in
                        worktreeRow(finding)
                    }
                if dev.findings.isEmpty, dev.issues.isEmpty {
                    ContentUnavailableView(
                        L10n.devNoFindings,
                        systemImage: "checkmark.circle",
                        description: Text(L10n.devNoFindings))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                }
            }
            .padding(24)
        }
    }

    @ViewBuilder
    private func section<Row: View>(
        title: String,
        empty: String?,
        findings: [DevFinding],
        @ViewBuilder row: @escaping (DevFinding) -> Row
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                if !findings.isEmpty {
                    Text(ByteCountFormatter.string(
                        fromByteCount: findings.reduce(0) { $0 + $1.allocatedBytes },
                        countStyle: .file))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let empty {
                Text(empty)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(findings) { finding in
                    row(finding)
                        .padding(12)
                        .background(.quaternary.opacity(0.35),
                                    in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func runtimeRow(_ finding: DevFinding) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "shippingbox")
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(runtimeTitle(finding))
                    .font(.headline)
                Text(finding.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(recommendationTitle(finding.recommendation))
                    .font(.caption)
                    .foregroundStyle(recommendationColor(finding.recommendation))
                if let availability = finding.pruneAvailability {
                    switch availability {
                    case .available(let target):
                        Text(targetTitle(target))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    case .disabled(let reason, let target):
                        if let target {
                            Text(targetTitle(target))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(pruneDisabledTitle(reason))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(ByteCountFormatter.string(
                fromByteCount: finding.allocatedBytes, countStyle: .file))
                .font(.callout.monospacedDigit())
            if let availability = finding.pruneAvailability {
                switch availability {
                case .available:
                    Button(L10n.devPrune) {
                        prune = PruneModel(
                            runtime: finding.runtime,
                            availability: availability,
                            runner: SystemContainerPruneRunner())
                    }
                    .buttonStyle(.borderedProminent)
                case .disabled:
                    Button(L10n.devOnlyRecommendation) {}
                        .disabled(true)
                }
            }
        }
        .revealOnHover(finding.url)
        .contextMenu {
            Button(L10n.diskReveal) {
                NSWorkspace.shared.activateFileViewerSelecting([finding.url])
            }
        }
    }

    private func containerRow(_ finding: DevFinding) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: binding(for: finding))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!dev.canSelect(finding))
            VStack(alignment: .leading, spacing: 4) {
                Text(bundleID(finding))
                    .font(.headline)
                Text(finding.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Text("\(L10n.devTotal): \(bytes(finding.allocatedBytes))")
                    if let cache = finding.cacheBytes {
                        Text("\(L10n.devCache): \(bytes(cache))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(cleanDisabledTitle(finding))
                    .font(.caption)
                    .foregroundStyle(finding.canCleanCache ? Color.secondary : Color.orange)
            }
            Spacer(minLength: 8)
            Text(recommendationTitle(finding.recommendation))
                .font(.caption)
                .foregroundStyle(recommendationColor(finding.recommendation))
        }
        .revealOnHover(revealURL(for: finding))
        .contextMenu {
            Button(L10n.diskReveal) {
                NSWorkspace.shared.activateFileViewerSelecting([revealURL(for: finding)])
            }
        }
    }

    private func worktreeRow(_ finding: DevFinding) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: binding(for: finding))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!dev.canSelect(finding))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(finding.url.lastPathComponent)
                        .font(.headline)
                    ForEach(Array(finding.statuses).sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { status in
                        Text(statusTitle(status))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(statusColor(status).opacity(0.18), in: Capsule())
                            .foregroundStyle(statusColor(status))
                    }
                }
                Text(finding.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 12) {
                    if let branch = finding.branch {
                        Text("\(L10n.devBranch): \(branch)")
                    }
                    if let commit = finding.lastCommit {
                        Text("\(L10n.devLastCommit): \(commit.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(cleanDisabledTitle(finding))
                    .font(.caption)
                    .foregroundStyle(finding.canCleanWorktree ? Color.secondary : Color.orange)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(bytes(finding.allocatedBytes))
                    .font(.callout.monospacedDigit())
                Text(recommendationTitle(finding.recommendation))
                    .font(.caption)
                    .foregroundStyle(recommendationColor(finding.recommendation))
            }
        }
        .revealOnHover(finding.url)
        .contextMenu {
            Button(L10n.diskReveal) {
                NSWorkspace.shared.activateFileViewerSelecting([finding.url])
            }
        }
    }

    private func undoBanner(_ report: CleanReport) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(L10n.spaceDoneSummary(
                count: report.succeeded.count,
                bytes: bytes(report.trashedBytes + report.deletedBytes)))
            Spacer()
            Button(L10n.undoTitle) {
                Task { await cleanup.undo() }
            }
            .disabled(cleanup.undoReport != nil)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private func binding(for finding: DevFinding) -> Binding<Bool> {
        Binding(
            get: { dev.selection.contains(finding.id) },
            set: { selected in
                if selected {
                    if dev.canSelect(finding) { dev.selection.insert(finding.id) }
                } else {
                    dev.selection.remove(finding.id)
                }
            })
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func revealURL(for finding: DevFinding) -> URL {
        if case .appContainer = finding.kind {
            let cache = finding.url.appendingPathComponent("Data/Library/Caches")
            if FileManager.default.fileExists(atPath: cache.path) {
                return cache
            }
        }
        return finding.url
    }

    private func runtimeTitle(_ finding: DevFinding) -> String {
        guard case .runtime(let runtime) = finding.kind else { return "" }
        return L10n.devRuntimeTitle(runtime)
    }

    private func bundleID(_ finding: DevFinding) -> String {
        guard case .appContainer(let id) = finding.kind else { return "" }
        return id
    }

    private func targetTitle(_ target: PruneTarget) -> String {
        var parts: [String] = []
        if let context = target.context { parts.append(context) }
        if let endpoint = target.endpoint { parts.append(endpoint) }
        if let os = target.operatingSystem { parts.append(os) }
        return parts.isEmpty ? L10n.devRuntimeTitle(target.runtime) : parts.joined(separator: " · ")
    }

    private func statusTitle(_ status: DevStatus) -> String {
        switch status {
        case .merged: return L10n.devStatusMerged
        case .stale: return L10n.devStatusStale
        case .dirty: return L10n.devStatusDirty
        case .detached: return L10n.devStatusDetached
        case .active: return L10n.devStatusActive
        case .unknown: return L10n.devStatusUnknown
        }
    }

    private func statusColor(_ status: DevStatus) -> Color {
        switch status {
        case .merged: return .green
        case .stale, .detached: return .orange
        case .dirty, .unknown: return .red
        case .active: return .secondary
        }
    }

    private func recommendationTitle(_ recommendation: DevRecommendation) -> String {
        switch recommendation {
        case .mergedClean: return L10n.devRecMergedClean
        case .staleClean: return L10n.devRecStaleClean
        case .dirty: return L10n.devRecDirty
        case .unmerged: return L10n.devRecUnmerged
        case .active: return L10n.devRecActive
        case .detached: return L10n.devRecDetached
        case .unknown: return L10n.devRecUnknown
        case .runtimeData: return L10n.devRecRuntimeData
        case .runtimePrunable: return L10n.devRecRuntimePrunable
        case .appCache: return L10n.devRecAppCache
        }
    }

    private func recommendationColor(_ recommendation: DevRecommendation) -> Color {
        switch recommendation {
        case .mergedClean, .runtimePrunable, .appCache: return .green
        case .staleClean, .detached: return .orange
        case .dirty, .unmerged, .unknown: return .red
        case .active, .runtimeData: return .secondary
        }
    }

    private func cleanDisabledTitle(_ finding: DevFinding) -> String {
        if finding.canCleanCache || finding.canCleanWorktree {
            return ""
        }
        if let reason = finding.cleanDisabledReason {
            switch reason {
            case .permissionDenied: return L10n.diskNoAccess
            case .protectedPath: return L10n.devCleanBlocked
            case .gitUnavailable: return L10n.devGitUnavailable
            case .unknownGitStatus: return L10n.devUnknownGitHint
            case .malformedWorktree: return L10n.devUnknownGitHint
            }
        }
        return L10n.devCleanBlocked
    }

    private func pruneDisabledTitle(_ reason: PruneDisabledReason) -> String {
        switch reason {
        case .cliMissing: return L10n.devPruneCliMissing
        case .dockerContextMismatch: return L10n.devPruneContextMismatch
        case .daemonUnavailable: return L10n.devPruneDaemonUnavailable
        case .unsupportedRuntime: return L10n.devPruneUnsupported
        case .dataPathMissing: return L10n.devPruneDataPathMissing
        }
    }

    private func issueTitle(_ issue: DevScanIssue) -> String {
        let reason: String
        switch issue.reason {
        case .permissionDenied: reason = L10n.diskNoAccess
        case .gitUnavailable: reason = L10n.devGitUnavailable
        case .malformedWorktree: reason = L10n.devUnknownGitHint
        case .runtimeUnavailable: reason = L10n.devPruneDaemonUnavailable
        case .dockerContextMismatch: reason = L10n.devPruneContextMismatch
        }
        return "\(sourceTitle(issue.source)): \(reason)"
    }

    private func sourceTitle(_ source: DevScanSource) -> String {
        switch source {
        case .docker: return L10n.devRuntimeTitle(.docker)
        case .colima: return L10n.devRuntimeTitle(.colima)
        case .orbStack: return L10n.devRuntimeTitle(.orbStack)
        case .podman: return L10n.devRuntimeTitle(.podman)
        case .appContainers: return L10n.devContainers
        case .worktrees: return L10n.devWorktrees
        }
    }
}

private extension DevFinding {
    var runtime: ContainerRuntime {
        if case .runtime(let runtime) = kind { return runtime }
        return .docker
    }
}

private struct PruneSheet: View {
    let prune: PruneModel
    let onFinished: () -> Void
    @Environment(\.dismiss) private var dismiss

    init(prune: PruneModel, onFinished: @escaping () -> Void) {
        self.prune = prune
        self.onFinished = onFinished
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.devPruneConfirmTitle)
                .font(.title2.bold())
            if let target = prune.target {
                Text("\(L10n.devTarget): \(targetTitle(target))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Text(command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))

            Text(L10n.devPruneWhat)
            Text(L10n.devPruneWhatNot)
                .foregroundStyle(.secondary)
            Text(L10n.devPruneNoUndo)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.red)
            Text(L10n.devPruneDiskImage)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let result = prune.result {
                Divider()
                Text(result.error == nil ? L10n.devPruneDone : L10n.devPruneFailed)
                    .font(.headline)
                if result.timedOut {
                    Text("Timeout").foregroundStyle(.orange)
                }
                Text(L10n.devPruneOutput)
                    .font(.caption.weight(.semibold))
                ScrollView {
                    Text([result.stdout, result.stderr]
                        .filter { !$0.isEmpty }
                        .joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
            }

            HStack {
                Spacer()
                if prune.state == .confirming {
                    Button(L10n.cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(L10n.devPruneRun) {
                        Task { await prune.run() }
                    }
                    .keyboardShortcut(.defaultAction)
                } else if prune.state == .running {
                    ProgressView()
                } else {
                    Button(L10n.cancel) { dismiss() }
                    Button(L10n.refresh) {
                        onFinished()
                        dismiss()
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 580)
    }

    private var command: String {
        switch prune.runtime {
        case .docker:
            let context = prune.target?.context
            if let context, !context.isEmpty {
                return "docker --context \(context) system prune --force"
            }
            return "docker system prune --force"
        case .podman: return "podman system prune --force"
        case .colima, .orbStack: return ""
        }
    }

    private func targetTitle(_ target: PruneTarget) -> String {
        [target.context, target.endpoint, target.operatingSystem]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
