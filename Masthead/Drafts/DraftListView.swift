import SiteKit
import SwiftUI
import SyncEngine

struct DraftListView: View {
    @Bindable var drafts: Drafts

    var body: some View {
        List(selection: $drafts.selection) {
            ForEach(drafts.drafts) { draft in
                DraftRow(draft: draft, isSyncing: drafts.syncing.contains(draft.id), canSync: drafts.canSync,
                         status: drafts.statuses[draft.id])
                    .tag(draft.id)
            }
        }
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
        .refreshable { await drafts.refresh() }
        .navigationTitle("Drafts")
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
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
            if drafts.canSync {
                ToolbarItem {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await drafts.refresh() }
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(drafts.isRefreshing)
                }
            }
        }
        .alert("Couldn't Delete the Draft", isPresented: Binding(
            get: { drafts.deleteProblem != nil }, set: { if !$0 { drafts.deleteProblem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(drafts.deleteProblem ?? "")
        }
    }
}

/// "+" with the kinds of post the site takes. ⌘N makes a post.
struct NewDraftMenu: View {
    let drafts: Drafts
    var onCreate: () -> Void = {}

    var body: some View {
        Menu("New", systemImage: "plus") {
            Button("Post", systemImage: "doc.richtext") { create(.post) }
                .keyboardShortcut("n", modifiers: .command)
            Button("Link Post", systemImage: "link") { create(.linkPost) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Note", systemImage: "text.bubble") { create(.micro) }
                .keyboardShortcut("n", modifiers: [.command, .option])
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
                    .font(draft.layout == .micro ? .body : .headline)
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
        .padding(.vertical, 4)
    }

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
