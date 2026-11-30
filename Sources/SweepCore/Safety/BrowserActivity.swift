import AppKit
import Foundation

/// "Browser is running" check, injected for tests.
public protocol BrowserActivityChecking: Sendable {
    func isRunning(bundleIdentifiers: [String]) -> Bool
}

/// Live check via `NSWorkspace`: both regular apps and background agents.
public struct SystemBrowserActivity: BrowserActivityChecking {
    public init() {}

    public func isRunning(bundleIdentifiers: [String]) -> Bool {
        guard !bundleIdentifiers.isEmpty else { return false }
        let running = Set(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return bundleIdentifiers.contains { running.contains($0) }
    }
}

/// Human-readable browser names for error messages.
public enum BrowserCatalog {
    public static func displayName(for bundleIdentifier: String) -> String {
        switch bundleIdentifier {
        case "com.apple.Safari":
            return "Safari"
        case "com.google.Chrome":
            return "Google Chrome"
        case "org.mozilla.firefox":
            return "Firefox"
        default:
            return bundleIdentifier
        }
    }

    public static func displayNames(for bundleIdentifiers: [String]) -> String {
        bundleIdentifiers.map(displayName(for:)).joined(separator: ", ")
    }
}
