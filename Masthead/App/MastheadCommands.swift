import SiteKit
import SwiftUI

/// What the open draft can do, for the menu bar. A nil action shows its item disabled.
struct DraftActions {
    var sync: (() -> Void)?
    var publish: (() -> Void)?
    /// Nil in the draft's own window, or where there's only one window.
    var openInNewWindow: (() -> Void)?
    var openPullRequest: (() -> Void)?
    var addImage: (() -> Void)?
    var delete: () -> Void
}

/// What the open published post can do, for the menu bar.
struct PostActions {
    var edit: (() -> Void)?
    var openOnSite: () -> Void
    var copyLink: () -> Void
}

/// A menu command's action. A struct rather than a bare closure, so a focused value holding it
/// doesn't invalidate the menu bar on every update.
struct MenuAction {
    let perform: () -> Void
    init(_ perform: @escaping () -> Void) { self.perform = perform }
    func callAsFunction() { perform() }
}

extension FocusedValues {
    /// The draft in the key window's editor.
    @Entry var draftActions: DraftActions?
    /// The published post in the key window's detail.
    @Entry var postActions: PostActions?
    /// Reloads what the key window's list shows: posts, drafts, the dictionary or link health.
    @Entry var refreshAction: MenuAction?
    /// Whether the key window's inspector is showing.
    @Entry var inspectorVisibility: Binding<Bool>?
    /// Markdown or Preview, when the window is too narrow to show both.
    @Entry var workspacePane: Binding<WorkspacePane>?
    /// Puts the cursor in the key window's list search field.
    @Entry var focusSearch: MenuAction?
}

/// The menu bar: every command the toolbars offer, with its shortcut, so they're all findable and
/// keep working when a toolbar item is hidden or a column is collapsed. iPad shows them when ⌘ is held.
struct MastheadCommands: Commands {
    let model: AppModel

    @FocusedValue(\.draftActions) private var draft
    @FocusedValue(\.postActions) private var post
    @FocusedValue(\.refreshAction) private var refresh
    @FocusedValue(\.inspectorVisibility) private var inspector
    @FocusedValue(\.workspacePane) private var pane
    @FocusedValue(\.focusSearch) private var focusSearch
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Post") { newDraft(.post) }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(model.workspace == nil)
            Button("New Link Post") { newDraft(.linkPost) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.workspace == nil)
            Button("New Note") { newDraft(.micro) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(model.workspace == nil)
            Divider()
            Button("Open in New Window") { draft?.openInNewWindow?() }
                .keyboardShortcut("o", modifiers: [.command, .option])
                .disabled(draft?.openInNewWindow == nil)
        }

        // After New rather than replacing Save: with more than one scene, SwiftUI drops a group
        // that replaces .saveItem.
        CommandGroup(after: .newItem) {
            Divider()
            Button("Sync Now") { draft?.sync?() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(draft?.sync == nil)
            Button("Publish…") { draft?.publish?() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(draft?.publish == nil)
            Button("Open Pull Request on GitHub") { draft?.openPullRequest?() }
                .disabled(draft?.openPullRequest == nil)
            Divider()
            Button("Edit Post as Draft") { post?.edit?() }
                .disabled(post?.edit == nil)
            Button("Open on tomarra.com") { post?.openOnSite() }
                .disabled(post == nil)
            Button("Copy Link to Post") { post?.copyLink() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(post == nil)
            Divider()
            Button("Delete Draft…") { draft?.delete() }
                .disabled(draft == nil)
        }

        CommandMenu("Insert") {
            Button("Image…") { draft?.addImage?() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(draft?.addImage == nil)
        }

        TextEditingCommands()
        CommandGroup(after: .textEditing) {
            Button("Search Posts") { focusSearch?() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(focusSearch == nil)
        }
        SidebarCommands()
        ToolbarCommands()

        CommandGroup(before: .sidebar) {
            Toggle("Preview Beside Markdown", isOn: $showsPreviewBeside)
                .keyboardShortcut("p", modifiers: [.command, .option])
            Toggle("Preview at Phone Width", isOn: $phoneWidth)
            Picker("Show", selection: pane ?? .constant(.markdown)) {
                ForEach(WorkspacePane.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(pane == nil)
            Divider()
            if let library = model.workspace?.library {
                Picker("Sort By", selection: Binding(get: { library.sort }, set: { library.sort = $0 })) {
                    ForEach(PostSort.allCases) { Text($0.name).tag($0) }
                }
            }
            Divider()
            Toggle("Inspector", isOn: inspector ?? .constant(false))
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(inspector == nil)
            Divider()
            Button("Refresh") { refresh?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(refresh == nil)
            Divider()
        }

        CommandMenu("Go") {
            go("Drafts", to: .drafts, key: "1")
            go("Published", to: .published, key: "2")
            go("Link Health", to: .linkHealth, key: "3")
            go("Dictionary", to: .dictionary, key: "4")
        }
    }

    private func go(_ title: String, to section: Library.Section, key: KeyEquivalent) -> some View {
        Button(title) {
            showMainWindow()
            model.workspace?.library.section = section
        }
        .keyboardShortcut(key, modifiers: .command)
        .disabled(model.workspace == nil)
    }

    private func newDraft(_ layout: PostLayout) {
        showMainWindow()
        model.newDraft(layout)
    }

    /// Brings the main window forward (reopening it if closed). iOS creates a new window instead,
    /// so it stays put there.
    private func showMainWindow() {
        #if os(macOS)
        openWindow(id: AppScene.main)
        #endif
    }
}
