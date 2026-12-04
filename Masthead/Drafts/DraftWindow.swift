import SwiftUI
import SyncEngine

/// A draft in a window of its own, sharing the main window's drafts, so edits show in both.
struct DraftWindow: View {
    let id: Draft.ID?
    @Environment(AppModel.self) private var model
    @State private var focus = FocusMode()

    var body: some View {
        Group {
            if let workspace = model.workspace, let id {
                NavigationStack {
                    DraftEditorView(library: workspace.library, drafts: workspace.drafts, id: id, isOwnWindow: true)
                }
                .environment(\.focusMode, focus)
            } else {
                ContentUnavailableView("Not Signed In", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("Sign in from the main window to open this draft."))
            }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 480)
        #endif
    }
}

#if os(macOS)
/// Publish in its own window on the Mac: the checks keep polling while the editor stays usable.
struct PublishWindow: View {
    let id: Draft.ID?
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let workspace = model.workspace, let id {
            PublishView(library: workspace.library, drafts: workspace.drafts, id: id, isWindow: true) { word in
                // Show the draft in the main window and select the word there.
                workspace.library.section = .drafts
                workspace.drafts.selection = id
                model.fixRequest = AppModel.FixRequest(draft: id, word: word)
                openWindow(id: AppScene.main)
            }
        } else {
            ContentUnavailableView("Not Signed In", systemImage: "person.crop.circle.badge.questionmark")
                .frame(minWidth: 480, minHeight: 320)
        }
    }
}
#endif
