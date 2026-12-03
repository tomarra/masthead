import EditorKit
import SiteKit
import SwiftUI
import SyncEngine

/// A draft open for writing: Markdown mode beside the preview, the sync status above, the inspector at the side.
struct DraftEditorView: View {
    let library: Library
    let drafts: Drafts
    let id: Draft.ID

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @State private var inspector = InspectorVisibility()
    @State private var confirmsDelete = false
    @State private var showsCompare = false
    @State private var editorProxy = MarkdownEditorProxy()

    var body: some View {
        if let draft = drafts.draft(id) {
            editor(draft)
        } else {
            ContentUnavailableView("Draft Deleted", systemImage: "trash")
        }
    }

    private func editor(_ draft: Draft) -> some View {
        PostWorkspace(styles: library.styles, text: draft.text, filename: draft.path.filename,
                      localImages: drafts.imageFiles(for: id)) {
            MarkdownEditor(text: Binding(get: { drafts.draft(id)?.text ?? "" }, set: { drafts.setText($0, for: id) }),
                           proxy: editorProxy)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            DraftStatusBar(draft: draft, isSyncing: drafts.syncing.contains(id), canSync: drafts.canSync) {
                showsCompare = true
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(draft) }
        .navigationTitle(draft.title ?? "Untitled")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar(draft) }
        .inspector(isPresented: inspector.binding(wide: sizeClass != .compact)) {
            DraftInspector(drafts: drafts, draft: draft, knownTags: library.index.tagCounts.map(\.tag))
                .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .sheet(isPresented: $showsCompare) {
            ConflictView(drafts: drafts, id: id)
        }
        .confirmationDialog("Delete this draft?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Draft", role: .destructive) { Task { await drafts.delete(id) } }
        } message: {
            if let pr = draft.remote?.pullRequest {
                Text("This closes draft PR #\(pr.number) and deletes its branch.")
            } else {
                Text("It hasn't synced, so it exists only on this device.")
            }
        }
        // Leaving the editor is one of the moments a draft syncs.
        .onDisappear { Task { await drafts.sync(id) } }
    }

    private func footer(_ draft: Draft) -> some View {
        let stats = ReadingStats(markdown: draft.body)
        return HStack {
            Text("\(stats.words.formatted()) words · \(stats.minutes) min read")
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }

    @ToolbarContentBuilder
    private func toolbar(_ draft: Draft) -> some ToolbarContent {
        ToolbarItemGroup {
            AddImageMenu(drafts: drafts, id: id, editor: editorProxy)
            if drafts.canSync {
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await drafts.sync(id) }
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(draft.syncBlocker != nil || draft.conflict != nil || drafts.syncing.contains(id))
                .help("Commit to the draft's branch now (⌘S)")
            }
            if let pr = draft.remote?.pullRequest {
                Button("Open Pull Request", systemImage: "arrow.up.forward.square") { openURL(pr.url) }
                    .help("Open draft PR #\(pr.number) on GitHub")
            }
            Button("Delete Draft", systemImage: "trash", role: .destructive) { confirmsDelete = true }
            InspectorToggle(isPresented: inspector.binding(wide: sizeClass != .compact))
        }
    }
}

/// "Draft PR #101 · synced 12 sec ago", or what's stopping the sync.
struct DraftStatusBar: View {
    let draft: Draft
    let isSyncing: Bool
    let canSync: Bool
    let compare: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            status
            Spacer(minLength: 0)
            if draft.conflict != nil {
                Button("Compare…", action: compare)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .font(.callout)
        .lineLimit(2)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08))
    }

    @ViewBuilder
    private var status: some View {
        if !canSync {
            Label("Syncing is off: drafts stay on this device", systemImage: "iphone").foregroundStyle(.secondary)
        } else if draft.conflict != nil {
            Label("This draft changed on another device too. Pick which version to keep.",
                  systemImage: "exclamationmark.2").foregroundStyle(.orange)
        } else if isSyncing {
            Label("Syncing…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
        } else if let error = draft.syncError {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        } else if let blocker = draft.syncBlocker {
            Label(blocker, systemImage: "iphone").foregroundStyle(.secondary)
        } else if let remote = draft.remote {
            Group {
                if let pr = remote.pullRequest {
                    Text("Draft PR #\(pr.number)").fontWeight(.medium)
                } else {
                    Text(remote.branch).fontDesign(.monospaced)
                }
                if let syncedAt = draft.syncedAt {
                    Text("·")
                    if draft.isDirty {
                        Text("edited since sync")
                    } else {
                        Text("synced \(Text(syncedAt, style: .relative)) ago")
                    }
                }
            }
            .foregroundStyle(draft.isDirty ? Color.secondary : Color.green)
        } else {
            Label("Not synced yet", systemImage: "iphone").foregroundStyle(.secondary)
        }
    }

    private var tint: Color {
        if draft.conflict != nil { return .orange }
        if draft.syncError != nil { return .red }
        return .clear
    }
}

/// Both versions of a conflicted draft, side by side (stacked on iPhone), and the choice of which wins.
struct ConflictView: View {
    let drafts: Drafts
    let id: Draft.ID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            Group {
                if let draft = drafts.draft(id), let conflict = draft.conflict {
                    let layout = sizeClass == .compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                    layout {
                        version("On this device", text: draft.text)
                        Divider()
                        version("On GitHub", text: conflict.text)
                    }
                } else {
                    ContentUnavailableView("No Conflict", systemImage: "checkmark.circle")
                }
            }
            .navigationTitle("Compare Versions")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu("Keep…") {
                        Button("Keep This Device's Version") {
                            Task { await drafts.keepMine(id) }
                            dismiss()
                        }
                        Button("Use GitHub's Version", role: .destructive) {
                            drafts.useTheirs(id)
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 520)
        #endif
    }

    private func version(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding(12)
            MarkdownTextView(text: text, fontSize: 12)
        }
    }
}
