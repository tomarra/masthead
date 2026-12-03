#if os(macOS)
import AppKit
import SiteKit

/// The Mac's Dock menu: start a post, link post or note without going to the window first.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard model?.workspace != nil else { return nil }
        let menu = NSMenu()
        for (title, layout) in [("New Post", PostLayout.post), ("New Link Post", .linkPost), ("New Note", .micro)] {
            let item = NSMenuItem(title: title, action: #selector(newDraft(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = layout.rawValue
            menu.addItem(item)
        }
        return menu
    }

    @objc private func newDraft(_ item: NSMenuItem) {
        guard let model, let raw = item.representedObject as? String else { return }
        NSApp.activate()
        model.openMainWindow?()
        model.newDraft(PostLayout(rawValue: raw))
    }
}
#endif
