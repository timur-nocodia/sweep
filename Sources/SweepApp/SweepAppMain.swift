import SwiftUI
import SweepUI

@main
struct SweepApp: App {
    @State private var state = AppState()
    @AppStorage("sweep.onboarding.completed") private var onboardingCompleted = false

    var body: some Scene {
        WindowGroup(L10n.appName) {
            RootView()
                .environment(state)
                .frame(minWidth: 860, minHeight: 540)
                .task { await state.load() }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button(L10n.scanAll) { Task { await state.scan(scope: .all) } }
                    .keyboardShortcut("r")
                    .disabled(!onboardingCompleted || state.isBusy || state.sidebarSelection == .disk)
                if let rule = state.selectedRule {
                    Button(L10n.scanRule(L10n.ruleTitle(rule))) {
                        Task { await state.scan(scope: .rule(rule.id)) }
                    }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!onboardingCompleted || state.isBusy || state.sidebarSelection == .disk)
                }
                Button(L10n.clean) { state.makePlan() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!onboardingCompleted || !state.canClean || state.sidebarSelection == .disk)
                Divider()
                Button(L10n.overview) { state.sidebarSelection = .overview }
                    .keyboardShortcut("1")
                    .disabled(!onboardingCompleted)
                Button(L10n.disk) { state.sidebarSelection = .disk }
                    .keyboardShortcut("2")
                    .disabled(!onboardingCompleted)
            }
        }

        Settings {
            SettingsView()
        }
    }
}
