import AppKit
import SwiftUI

/// Small magnifying glass on the right: appears when hovering over a row and opens
/// the item in Finder. Width is reserved so rows do not jump.
struct RevealOnHoverModifier: ViewModifier {
    let url: URL
    @State private var hovering = false

    func body(content: Content) -> some View {
        HStack(spacing: 6) {
            content
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovering ? Color.accentColor : Color.secondary)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
            .help(L10n.diskReveal)
            .accessibilityLabel(Text(L10n.diskReveal))
        }
        .onHover { hovering = $0 }
    }
}

extension View {
    func revealOnHover(_ url: URL) -> some View {
        modifier(RevealOnHoverModifier(url: url))
    }
}
