import SiteKit
import SwiftUI
import SyncEngine

struct DraftListView: View {
    @Bindable var drafts: Drafts
    @State private var showsRecovery = false
    @State private var pendingDelete: Set<Draft.ID> = []
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some View {
        list
            #if os(macOS)
            .contextMenu(forSelectionType: Draft.ID.self) { ids in
                menu(ids)
            } primaryAction: { ids in
                // Double-click opens the draft in its own window.
                for id in ids { openWindow(id: AppScene.draft, value: id) }
            }
            #else
            // No primary action: a tap still opens the draft in place.
            .contextMenu(forSelectionType: Draft.ID.self) { ids in menu(ids) }
            #endif
            #if os(macOS)
            // The Delete key (and Edit › Delete) on the selected drafts.
            .onDeleteCommand { pendingDelete = drafts.selectedIDs }
            #endif
            .deleteDraftConfirmation(drafts: drafts, pending: $pendingDelete)
        .overlay {
            if drafts.drafts.isEmpty {
                ContentUnavailableView {
                    Label("No Drafts", systemImage: "square.and.pencil")
                } description: {
                    Text("A draft syncs to its own branch and draft PR once it has a title or a first paragraph.")
                } actions: {
                    Button("New Post") { drafts.create(.post) }
                }
            }
        }
        .sheet(isPresented: $showsRecovery) { UnreadableDraftsView(drafts: drafts) }
        .refreshable { await drafts.refresh() }
        .navigationTitle("Drafts")
        #if os(macOS)
        .navigationSubtitle(drafts.selectedIDs.count > 1 ? "\(drafts.selectedIDs.count) selected"
                            : drafts.drafts.count == 1 ? "1 draft" : "\(drafts.drafts.count) drafts")
        #endif
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if !drafts.unreadableFiles.isEmpty {
                    Button("Recover Draft Files…") { showsRecovery = true }
                    Banner(text: "Could not read draft files: " + drafts.unreadableFiles.joined(separator: ", ") + ". Originals were preserved.", systemImage: "exclamationmark.triangle", tint: .red)
                }
                if !drafts.saveProblems.isEmpty {
                    Banner(text: "Some drafts could not be saved on this device. Keep Masthead open and retry saving.", systemImage: "externaldrive.badge.exclamationmark", tint: .red)
                    Button("Retry Local Saves") { drafts.flushSaves() }
                }
                if let problem = drafts.problem {
                    Banner(text: problem, systemImage: "exclamationmark.triangle", tint: .red)
                }
                if let problem = drafts.captureProblem {
                    Banner(text: problem, systemImage: "tray.and.arrow.down", tint: .orange)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                NewDraftMenu(drafts: drafts)
            }
            // Always there, disabled when signed out: toolbar items that come and go can make NSToolbar
            // throw mid-layout (see PostWorkspace's pane picker).
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await drafts.refresh() }
                }
                .disabled(!drafts.canSync || drafts.isRefreshing)
                .help("Check GitHub for drafts started on other devices (⌘R)")
            }
        }
        .focusedSceneValue(\.refreshAction, !drafts.canSync || drafts.isRefreshing ? nil : MenuAction { Task { await drafts.refresh() } })
        .alert("Couldn't Delete the Draft", isPresented: Binding(
            get: { drafts.deleteProblem != nil }, set: { if !$0 { drafts.deleteProblem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(drafts.deleteProblem ?? "")
        }
    }

    private func menu(_ ids: Set<Draft.ID>) -> some View {
        DraftContextMenu(ids: ids, drafts: drafts, delete: { pendingDelete = ids },
                         openInWindow: supportsMultipleWindows ? { openWindow(id: AppScene.draft, value: $0) } : nil)
    }

    /// Several drafts can be selected on the Mac, to sync or delete together. iPhone and iPad keep
    /// tap-to-open.
    private var list: some View {
        #if os(macOS)
        List(selection: $drafts.selectedIDs) { rows }
        #else
        List(selection: $drafts.selection) { rows }
        #endif
    }

    private var rows: some View {
        ForEach(drafts.drafts) { draft in
            DraftRow(draft: draft, isSyncing: drafts.syncing.contains(draft.id), canSync: drafts.canSync,
                     status: drafts.statuses[draft.id])
                .tag(draft.id)
        }
    }
}

/// "+" with the kinds of post the site takes.
struct NewDraftMenu: View {
    let drafts: Drafts
    var onCreate: () -> Void = {}

    var body: some View {
        Menu("New", systemImage: "plus") {
            // File › New Post (⌘N), New Link Post (⇧⌘N) and New Note (⌥⌘N) carry the shortcuts.
            Button("Post", systemImage: "doc.richtext") { create(.post) }
            Button("Link Post", systemImage: "link") { create(.linkPost) }
            Button("Note", systemImage: "text.bubble") { create(.micro) }
        } primaryAction: {
            create(.post)
        }
        .help("New post (⌘N), link post (⇧⌘N) or note (⌥⌘N)")
    }

    private func create(_ layout: PostLayout) {
        drafts.create(layout)
        onCreate()
    }
}

/// Right-click on one draft, or on several selected ones.
private struct DraftContextMenu: View {
    let ids: Set<Draft.ID>
    let drafts: Drafts
    let delete: () -> Void
    /// Nil where there's one window only (iPhone).
    let openInWindow: ((Draft.ID) -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let selected = drafts.drafts.filter { ids.contains($0.id) }
        if selected.count == 1, let draft = selected.first {
            single(draft)
        } else if !selected.isEmpty {
            let syncable = selected.filter(canSync)
            Button("Sync \(syncable.count) Drafts", systemImage: "arrow.triangle.2.circlepath") {
                Task { for draft in syncable { await drafts.sync(draft.id) } }
            }
            .disabled(syncable.isEmpty)
            Divider()
            Button("Delete \(selected.count) Drafts…", systemImage: "trash", role: .destructive, action: delete)
        }
    }

    @ViewBuilder
    private func single(_ draft: Draft) -> some View {
        if let openInWindow {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") { openInWindow(draft.id) }
            Divider()
        }
        Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") { Task { await drafts.sync(draft.id) } }
            .disabled(!canSync(draft))
        Button(draft.publishing == nil ? "Publish…" : "Publish Status…", systemImage: "paperplane") {
            drafts.selection = draft.id
            model.publishRequest = draft.id
        }
        .disabled(!drafts.canSync || draft.remote?.pullRequest == nil)
        Divider()
        if let pr = draft.remote?.pullRequest {
            Button("Open Pull Request #\(pr.number)", systemImage: "arrow.up.forward.square") { openURL(pr.url) }
        }
        if let branch = draft.remote?.branch {
            Button("Copy Branch Name", systemImage: "doc.on.doc") { Pasteboard.copy(branch) }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
    }

    private func canSync(_ draft: Draft) -> Bool {
        drafts.canSync && !draft.isMerged && draft.syncBlocker == nil && draft.conflict == nil && !drafts.syncing.contains(draft.id)
    }
}

private struct DraftRow: View {
    let draft: Draft
    let isSyncing: Bool
    let canSync: Bool
    var status: PublishStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if draft.layout == .linkPost {
                    Image(systemName: "link").foregroundStyle(.secondary).imageScale(.small)
                } else if draft.layout == .micro {
                    Image(systemName: "text.bubble").foregroundStyle(.secondary).imageScale(.small)
                }
                Text(draft.displayTitle ?? (draft.layout == .micro ? "Empty note" : "Untitled"))
                    .font(draft.layout == .micro ? .body : Self.titleFont)
                    .foregroundStyle(draft.displayTitle == nil ? .secondary : .primary)
                    .lineLimit(2)
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                badge
                Text("\(ReadingStats(markdown: draft.body).words.formatted()) words")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, Self.verticalPadding)
        .accessibilityElement(children: .combine)
    }

    #if os(macOS)
    private static let titleFont = Font.body.weight(.semibold)
    private static let verticalPadding = 2.0
    #else
    private static let titleFont = Font.headline
    private static let verticalPadding = 4.0
    #endif

    private var subtitle: String {
        let kind: String = if draft.isEdit { "Edit" } else {
            switch draft.layout {
            case .linkPost: "Link post"
            case .micro: "Note"
            default: "Post"
            }
        }
        if let pr = draft.remote?.pullRequest { return "\(kind) · \(draft.publishing == nil ? "Draft PR" : "PR") #\(pr.number)" }
        if draft.isEdit { return draft.isDirty ? "Edit · on this device only" : "Edit · no changes yet" }
        return "\(kind) · on this device only"
    }

    @ViewBuilder
    private var badge: some View {
        if draft.isMerged {
            Chip(text: status?.stage == .live ? "Live" : "Merged", tint: .green)
        } else if draft.publishing != nil, let stage = status?.stage, stage == .checksFailing {
            Chip(text: "Checks failing", tint: .red)
        } else if draft.publishing != nil {
            Chip(text: "Publishing", tint: .blue)
        } else if draft.conflict != nil {
            Chip(text: "Changed elsewhere", tint: .orange)
        } else if draft.syncError != nil {
            Chip(text: "Sync failed", tint: .red)
        } else if isSyncing {
            Chip(text: "Syncing…", tint: .secondary)
        } else if draft.remote == nil || !canSync {
            Chip(text: "Not synced yet", tint: .secondary)
        } else if draft.isDirty {
            Chip(text: "Edited", tint: .blue)
        } else {
            Chip(text: "Synced", tint: .green)
        }
    }
}

struct Chip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: .rect(cornerRadius: 4))
    }
}
