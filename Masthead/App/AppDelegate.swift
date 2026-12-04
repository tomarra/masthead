#if os(macOS)
import AppKit
import SiteKit

/// The Mac's Dock menu (start a post, link post or note without going to the window first) and
/// Services › New Masthead Note (selected text in any app becomes a note).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel? {
        didSet { NSApp.servicesProvider = self }
    }

    /// Services › New Masthead Note, declared under NSServices in Info.plist.
    @objc func newNote(_ pasteboard: NSPasteboard, userData: String?, error message: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let model, let workspace = model.workspace else {
            message.pointee = "Sign in to Masthead first." as NSString
            return
        }
        do {
            let capture = try IntentCapture.note(text: pasteboard.string(forType: .string) ?? "")
            try workspace.drafts.adoptText(capture)
            workspace.library.section = .drafts
            NSApp.activate()
            model.openMainWindow?()
        } catch {
            message.pointee = ((error as? IntentCapture.Problem).map { String(localized: $0.localizedStringResource) }
                             ?? error.localizedDescription) as NSString
        }
    }

    /// How long quitting waits for unsynced drafts to commit before it goes ahead anyway. They're
    /// saved on disk first either way, and sync on the next launch.
    static let quitSyncTimeout: Duration = .seconds(5)
    private var isQuitting = false

    /// Saves every draft now (edits wait half a second before saving), then gives unsynced ones a
    /// few seconds to commit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let drafts = model?.workspace?.drafts else { return .terminateNow }
        drafts.flushSaves()
        guard drafts.hasUnsyncedEdits else { return .terminateNow }
        guard !isQuitting else { return .terminateLater }
        isQuitting = true
        Task { await drafts.syncAllDirty(); finishQuitting(sender) }
        Task { try? await Task.sleep(for: Self.quitSyncTimeout); finishQuitting(sender) }
        return .terminateLater
    }

    private func finishQuitting(_ sender: NSApplication) {
        guard isQuitting else { return }
        isQuitting = false
        model?.workspace?.drafts.flushSaves()
        sender.reply(toApplicationShouldTerminate: true)
    }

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
