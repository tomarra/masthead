import SwiftUI

/// Focus mode: only the text. The window's sidebar, list, toolbar and inspector go away until it's
/// turned off (⇧⌘↩, View › Focus Mode, or the button in the corner).
@MainActor
@Observable
final class FocusMode {
    var isOn = false
}

extension EnvironmentValues {
    /// The window's focus mode, when it has one to offer.
    @Entry var focusMode: FocusMode?
}

/// The way out of focus mode, since the toolbar that would hold it is hidden: a small button in the
/// corner, faint until the pointer comes near (always visible on touch screens).
struct ExitFocusButton: View {
    let focus: FocusMode
    @State private var isHovering = false

    var body: some View {
        Button("Exit Focus Mode", systemImage: "arrow.down.right.and.arrow.up.left") {
            withAnimation { focus.isOn = false }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .help("Exit focus mode (⇧⌘↩)")
        #if os(macOS)
        .opacity(isHovering ? 1 : 0.25)
        .onHover { isHovering = $0 }
        #endif
        .padding(12)
        .keyboardShortcut(.cancelAction)
    }
}
