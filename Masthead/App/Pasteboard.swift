#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The general pasteboard, for the Copy items in context menus.
@MainActor
enum Pasteboard {
    static func copy(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }
}
