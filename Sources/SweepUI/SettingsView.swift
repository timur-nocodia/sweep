import AppKit
import SwiftUI
import SweepCore

/// Settings per HIG: a separate Settings scene, app data only.
public struct SettingsView: View {
    public init() {}

    private let paths = AppPaths.live()

    @AppStorage("sweep.onboarding.completed") private var onboardingCompleted = true

    public var body: some View {
        Form {
            Section(L10n.settingsAbout) {
                LabeledContent(L10n.appName, value: version)
                Text(L10n.settingsLocalNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.settingsData) {
                LabeledContent(L10n.settingsSupportPath) {
                    Text(paths.support.path)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                HStack {
                    Button(L10n.showInFinder) {
                        NSWorkspace.shared.activateFileViewerSelecting([paths.support])
                    }
                    Button(L10n.openRulesFolder) {
                        NSWorkspace.shared.open(paths.userRules)
                    }
                }
                Text(L10n.settingsRulesNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.settingsAccess) {
                Button(L10n.settingsOnboarding) {
                    onboardingCompleted = false
                }
                Text(L10n.onboardingPermissionsHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding(20)
    }

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? "0.1.0"
    }
}
