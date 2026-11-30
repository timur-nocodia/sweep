import AppKit
import Combine
import SwiftUI

/// First launch: explain why the permissions are needed.
/// Permissions already granted are detected automatically and are not shown as a request;
/// TCC prompts for missing folders appear on their own after a short delay.
/// macOS does not prompt for Full Disk Access: we send the user to System Settings and
/// re-check the status when they return to the app.
public struct OnboardingView: View {
    public init(
        checker: any PermissionChecking = PermissionChecker(),
        onFinish: @escaping () -> Void
    ) {
        self.checker = checker
        self.onFinish = onFinish
    }

    private let checker: any PermissionChecking
    private let onFinish: () -> Void

    @State private var status = PermissionStatus()
    @State private var checking = true
    @State private var hasAutoChecked = false

    private var ready: Bool {
        status.foldersGranted && status.fullDiskAccess
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                accessBanner
                if !status.foldersGranted {
                    foldersCard
                }
                if !status.fullDiskAccess {
                    fdaCard
                }
                footer
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .task {
            await autoCheck()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            guard hasAutoChecked, !checking else { return }
            Task { await refreshStatus() }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.onboardingTitle)
                    .font(.largeTitle.bold())
                Text(L10n.onboardingSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var accessBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            if checking {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: ready
                    ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(ready ? Color.green : Color.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(bannerTitle)
                    .font(.headline)
                    .foregroundStyle(bannerTint)
                Text(bannerDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var foldersCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.onboardingFoldersBody)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    folderStatusIcon
                    Text(folderStatusText)
                        .font(.callout)
                        .foregroundStyle(folderTint)
                    Spacer()
                    if !checking {
                        if status.foldersChecked {
                            Button(L10n.onboardingOpenSettings) {
                                openSettings("Privacy_FilesAndFolders")
                            }
                        } else {
                            Button(L10n.onboardingFoldersAction) {
                                requestFolders()
                            }
                        }
                    }
                }

                if status.foldersChecked {
                    HStack(spacing: 14) {
                        ForEach(StandardFolder.allCases) { folder in
                            let granted = status.folders[folder] == true
                            Label(
                                L10n.folderName(folder),
                                systemImage: granted
                                    ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(granted ? Color.green : Color.orange)
                        }
                    }
                }
            }
            .padding(4)
        } label: {
            Label(L10n.onboardingFoldersTitle, systemImage: "folder.badge.person.crop")
                .font(.headline)
        }
    }

    private var fdaCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.onboardingFDABody)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Image(systemName: status.fullDiskAccess
                        ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(
                            status.fullDiskAccess ? Color.green : Color.orange)
                    Text(status.fullDiskAccess
                        ? L10n.onboardingFDAGranted : L10n.onboardingFDAMissing)
                        .font(.callout)
                        .foregroundStyle(
                            status.fullDiskAccess ? Color.green : Color.orange)
                    Spacer()
                    if checking {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(L10n.onboardingFDAAction) {
                            openSettings("Privacy_AllFiles")
                        }
                    }
                }
            }
            .padding(4)
        } label: {
            Label(L10n.onboardingFDATitle, systemImage: "externaldrive.badge.checkmark")
                .font(.headline)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.onboardingPrivacyNote)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(L10n.onboardingPermissionsHint)
                .font(.caption)
                .foregroundStyle(.tertiary)
            HStack {
                Button(L10n.onboardingSkip) { onFinish() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(ready ? L10n.onboardingStart : L10n.onboardingContinue) {
                    onFinish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var bannerTitle: String {
        if checking { return L10n.checkingAccess }
        return ready ? L10n.onboardingAllGranted : L10n.onboardingSomeMissing
    }

    private var bannerDetail: String {
        if checking { return L10n.onboardingCheckingHint }
        return ready ? L10n.onboardingAllGrantedHint : L10n.onboardingSomeMissingHint
    }

    private var bannerTint: Color {
        if checking { return .secondary }
        return ready ? .green : .orange
    }

    private var folderStatusText: String {
        if checking { return L10n.checkingAccess }
        guard status.foldersChecked else { return L10n.onboardingFoldersUnknown }
        return status.foldersGranted
            ? L10n.onboardingFoldersGranted : L10n.onboardingFoldersDenied
    }

    private var folderTint: Color {
        if checking || !status.foldersChecked { return .secondary }
        return status.foldersGranted ? .green : .orange
    }

    @ViewBuilder
    private var folderStatusIcon: some View {
        if checking {
            ProgressView().controlSize(.small)
        } else if !status.foldersChecked {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        } else if status.foldersGranted {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
        }
    }

    private func autoCheck() async {
        checking = true
        // Let the screen appear first so TCC prompts do not look unexpected.
        do {
            try await Task.sleep(for: .milliseconds(600))
        } catch {
            return
        }
        let newStatus = await checker.requestFolderAccess()
        await MainActor.run {
            withAnimation(.snappy) {
                status = newStatus
                checking = false
                hasAutoChecked = true
            }
        }
    }

    private func refreshStatus() async {
        checking = true
        let newStatus = await checker.requestFolderAccess()
        await MainActor.run {
            withAnimation(.snappy) {
                status = newStatus
                checking = false
            }
        }
    }

    private func requestFolders() {
        Task { await refreshStatus() }
    }

    private func openSettings(_ anchor: String) {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
        else { return }
        NSWorkspace.shared.open(url)
    }
}
