import EditorKit
import SiteKit
import SwiftUI
import SyncEngine

/// A draft open for writing: Write or Markdown mode beside the preview, the sync status above, the inspector at the side.
struct DraftEditorView: View {
    let library: Library
    let drafts: Drafts
    let id: Draft.ID
    /// True in a draft's own window, which has no "Open in New Window".
    var isOwnWindow = false

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @AppStorage(Preferences.editorFontSizeKey) private var fontSize = Preferences.defaultEditorFontSize
    /// Write or Markdown, for every draft: switching is a way of working, not a property of one post.
    @AppStorage("editorMode") private var editorMode: EditorMode = .write
    @Environment(\.focusMode) private var focusMode
    @FocusState private var focusedField: DraftField?
    // Not @State: SwiftUI only installs a DynamicProperty's own @AppStorage and @State when it's a
    // direct property of the view, so wrapped in @State the toggle wrote the setting but never redrew.
    private var inspector = InspectorVisibility()
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: Set<Draft.ID> = []
    @State private var images = ImageImport()
    @State private var showsCompare = false
    @State private var showsHistory = false
    @State private var editorProxy = MarkdownEditorProxy()
    @State private var showsPublish = false
    /// A word to select once the Publish sheet has closed.
    @State private var pendingFix: String?

    var body: some View {
        if let draft = drafts.draft(id) {
            editor(draft)
        } else {
            ContentUnavailableView("Draft Deleted", systemImage: "trash")
                .onAppear {
                    // A draft's own window has nothing left to show: close it rather than leave a
                    // window whose toolbar just emptied.
                    if isOwnWindow { dismiss() }
                }
        }
    }

    private func editor(_ draft: Draft) -> some View {
        PostWorkspace(styles: library.styles, text: draft.text, filename: draft.path.filename,
                      localImages: drafts.imageFiles(for: id)) {
            if draft.isMerged {
                MarkdownTextView(text: draft.text, fontSize: fontSize)
            } else {
                MarkdownEditor(text: Binding(get: { drafts.draft(id)?.text ?? "" }, set: { drafts.setText($0, for: id) }),
                               fontSize: fontSize,
                               mode: editorMode,
                               proxy: editorProxy,
                               flaggedWords: Set(drafts.statuses[id]?.spelling.map(\.issue.word) ?? []),
                               // Drop an image from Finder or paste a screenshot: it's converted like Add Image.
                               imageIntake: images.intake(drafts: drafts, id: id),
                               pasteURL: takePastedLink,
                               insertImage: { images.showsPhotoPicker = true },
                               resolveImage: imageResolver(),
                               knownWords: library.knownWords)
            }
        }
        #if os(macOS)
        .focusSection()
        #endif
        .safeAreaInset(edge: .top, spacing: 0) {
            if let problem = drafts.saveProblems[id] {
                VStack {
                    Text("Not saved on this device: " + problem).foregroundStyle(.red)
                    Button("Retry Save") { drafts.flushSaves() }
                }
            }
            let status = DraftStatusBar(draft: draft, isSyncing: drafts.syncing.contains(id), canSync: drafts.canSync,
                                        publishStatus: drafts.statuses[id], compare: { showsCompare = true }, publish: showPublish)
            // In a draft's own Mac window the usual "Draft PR #101 · synced" is the window's subtitle,
            // and the bar is for what needs attention. The main window's split view shows no detail
            // subtitle, so the bar stays there.
            if !(Self.isMac && isOwnWindow) && !isFocused || status.needsAttention { status }
        }
        .overlay(alignment: .topTrailing) {
            if let focusMode, focusMode.isOn { ExitFocusButton(focus: focusMode) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(draft) }
        .navigationTitle(draft.layout == .micro ? "Note" : draft.title ?? "Untitled")
        #if os(macOS)
        .navigationSubtitle(DraftStatusBar.summary(draft: draft, isSyncing: drafts.syncing.contains(id), canSync: drafts.canSync,
                                                   publishStatus: drafts.statuses[id]))
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar(id: "draft") { toolbar(draft) }
        #if os(macOS)
        .toolbarVisibility(isFocused ? .hidden : .automatic, for: .windowToolbar)
        #else
        .toolbarVisibility(isFocused ? .hidden : .automatic, for: .navigationBar)
        #endif
        .focusedSceneValue(\.draftActions, actions(draft))
        .focusedSceneValue(\.inspectorVisibility, inspectorShown)
        .focusedSceneValue(\.editorMode, draft.isMerged ? nil : $editorMode)
        .focusedSceneValue(\.focusMode, focusMode.map { focus in
            Binding(get: { focus.isOn }, set: { on in withAnimation { focus.isOn = on } })
        })
        // Publish… from a context menu or another window.
        .onChange(of: model.publishRequest, initial: true) { _, request in
            guard request == id else { return }
            model.publishRequest = nil
            if canPublish(draft) { showPublish() }
        }
        // "Fix in Editor" from the Publish window.
        .onChange(of: model.fixRequest, initial: true) { _, request in
            guard let request, request.draft == id else { return }
            model.fixRequest = nil
            Task { @MainActor in editorProxy.select(word: request.word) }
        }
        .inspector(isPresented: inspectorShown) {
            DraftInspector(drafts: drafts, draft: draft, knownTags: library.index.tagCounts.map(\.tag), focus: $focusedField)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
                #if os(macOS)
                .focusSection()
                // Esc in the inspector goes back to the text.
                .onExitCommand { focusedField = nil; editorProxy.focus() }
                #endif
        }
        // A new draft starts where its first words go: the title, or the body of a note.
        .task(id: id) {
            guard !draft.hasContent, draft.remote == nil, !draft.isEdit else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if draft.layout != .micro, inspector.binding(wide: sizeClass != .compact).wrappedValue {
                focusedField = .title
            } else {
                editorProxy.focus()
            }
        }
        .imageImport(images, drafts: drafts, id: id, editor: editorProxy)
        .sheet(isPresented: $showsHistory) { DraftRecoveryView(drafts: drafts, id: id) }
        .sheet(isPresented: $showsCompare) {
            ConflictView(drafts: drafts, id: id)
        }
        .sheet(isPresented: $showsPublish, onDismiss: {
            if let word = pendingFix {
                pendingFix = nil
                // Let the editor take focus back after the sheet is gone.
                Task { @MainActor in editorProxy.select(word: word) }
            }
        }) {
            PublishView(library: library, drafts: drafts, id: id) { word in
                pendingFix = word
                showsPublish = false
            }
        }
        // Draft PRs run CI too: keep the checks in the status bar current while writing.
        .task(id: draft.remote?.pullRequest?.number) {
            guard draft.remote?.pullRequest != nil else { return }
            while !Task.isCancelled {
                // The Publish sheet, or the Mac's Publish window, polls on its own meanwhile.
                if !showsPublish { await drafts.refreshStatusIfStale(id) }
                // ETags make an unchanged poll free, so this can follow the spec's 15 s while on screen.
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .deleteDraftConfirmation(drafts: drafts, pending: $pendingDelete)
        // Leaving the editor is one of the moments a draft syncs.
        .onDisappear { Task { await drafts.sync(id) } }
    }

    private var isFocused: Bool { focusMode?.isOn ?? false }

    /// The inspector, hidden in focus mode without forgetting it was open.
    private var inspectorShown: Binding<Bool> {
        let shown = inspector.binding(wide: sizeClass != .compact)
        return Binding(get: { !isFocused && shown.wrappedValue }, set: { if !isFocused { shown.wrappedValue = $0 } })
    }

    /// Write mode's image cards: the draft's own images from disk, the rest from the site.
    private func imageResolver() -> (String) -> URL? {
        let local = drafts.imageFiles(for: id)
        return { name in
            if let file = local[name] { return file }
            if name.contains("://") { return URL(string: name) }
            return Site.url.appending(path: PostImage.repoPath(name))
        }
    }

    /// A web address pasted into a new link post's text becomes its link, and the page's title its
    /// title when there's none yet. Anywhere else it pastes as usual.
    private func takePastedLink(_ url: URL) -> Bool {
        guard let current = drafts.draft(id), current.layout == .linkPost, var post = current.post,
              (post.linkURL ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        post.linkURL = url.absoluteString
        drafts.setText(post.serialized(), for: id)
        drafts.suggestTitle(for: url, in: id)
        return true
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
        // A hairline above, like the status bars in Mac editors.
        .overlay(alignment: .top) { Divider() }
    }

    private func canPublish(_ draft: Draft) -> Bool {
        drafts.canSync && draft.remote?.pullRequest != nil
    }

    private func canSync(_ draft: Draft) -> Bool {
        drafts.canSync && !draft.isMerged && draft.syncBlocker == nil && draft.conflict == nil && !drafts.syncing.contains(id)
    }

    private func actions(_ draft: Draft) -> DraftActions {
        DraftActions(
            sync: canSync(draft) ? { Task { await drafts.sync(id) } } : nil,
            publish: canPublish(draft) ? { showPublish() } : nil,
            openInNewWindow: isOwnWindow || !supportsMultipleWindows ? nil : { openWindow(id: AppScene.draft, value: id) },
            openPullRequest: draft.remote?.pullRequest.map { pr in { openURL(pr.url) } },
            addImage: draft.isMerged || images.isProcessing ? nil : { images.importsFile = true },
            addImagePair: draft.isMerged || images.isProcessing ? nil : { images.startPair() },
            editor: draft.isMerged ? nil : editorProxy,
            delete: { pendingDelete = [id] })
    }

    /// On iPhone (compact width) the less-used actions go in the toolbar's overflow menu, leaving the
    /// mode picker, Add Image, the inspector and Publish in the bar, as the PhoneEditor storyboard has it.
    private var secondaryPlacement: ToolbarItemPlacement {
        #if os(iOS)
        sizeClass == .compact ? .secondaryAction : .automatic
        #else
        .automatic
        #endif
    }

    /// Customizable on the Mac (View › Customize Toolbar…). Open Pull Request and Delete start hidden
    /// there, since File has both; iPhone and iPad have no menu bar, so they show.
    private func toolbar(_ draft: Draft) -> some CustomizableToolbarContent {
        Group {
            ToolbarItem(id: "editorMode") {
                Picker("Editor", selection: $editorMode) {
                    ForEach(EditorMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(draft.isMerged)
                .help("Write shows the post styled; Markdown shows every character (⇧⌘M)")
            }
            ToolbarItem(id: "addImage") {
                AddImageMenu(images: images)
                    .disabled(draft.isMerged)
            }
            ToolbarItem(id: "history", placement: secondaryPlacement) {
                Button("History and Export", systemImage: "clock.arrow.circlepath") { showsHistory = true }
            }
            ToolbarItem(id: "sync", placement: secondaryPlacement) {
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await drafts.sync(id) }
                }
                .disabled(!canSync(draft))
                .help("Commit to the draft's branch now (⌘S)")
            }
            ToolbarItem(id: "openPullRequest", placement: secondaryPlacement, showsByDefault: Self.showsSecondaryItems) {
                Button("Open Pull Request", systemImage: "arrow.up.forward.square") {
                    if let pr = draft.remote?.pullRequest { openURL(pr.url) }
                }
                .disabled(draft.remote?.pullRequest == nil)
                .help(draft.remote?.pullRequest.map { "Open draft PR #\($0.number) on GitHub" } ?? "Opens once the draft has synced")
            }
            ToolbarItem(id: "delete", placement: secondaryPlacement, showsByDefault: Self.showsSecondaryItems) {
                Button("Delete Draft", systemImage: "trash", role: .destructive) { pendingDelete = [id] }
                    .help("Delete this draft and close its draft PR")
            }
            ToolbarItem(id: "inspector") {
                InspectorToggle(isPresented: inspectorShown)
            }
            ToolbarItem(id: "publish", placement: .primaryAction) {
                publishButton(draft)
            }
        }
    }

    @ViewBuilder
    private func publishButton(_ draft: Draft) -> some View {
        let title = draft.publishing == nil ? "Publish…" : "Publish Status"
        #if os(macOS)
        // The one prominent action, as text, the way Mail's Send or Pages' Share stand out.
        Button(title, action: showPublish)
            .buttonStyle(.borderedProminent)
            .disabled(!canPublish(draft))
            .help("Mark the PR ready, watch the checks, merge and deploy (⇧⌘P)")
        #else
        Button(title, systemImage: "paperplane", action: showPublish)
            .disabled(!canPublish(draft))
        #endif
    }

    /// Publish opens in a window of its own on the Mac, so the editor stays usable while checks
    /// run; a sheet elsewhere.
    private func showPublish() {
        #if os(macOS)
        openWindow(id: AppScene.publish, value: id)
        #else
        showsPublish = true
        #endif
    }

    #if os(macOS)
    private static let showsSecondaryItems = false
    private static let isMac = true
    #else
    private static let showsSecondaryItems = true
    private static let isMac = false
    #endif
}

extension View {
    /// Asks before deleting the drafts in `pending`, saying what else goes with them. Cancel is the
    /// default button, so Return never deletes.
    func deleteDraftConfirmation(drafts: Drafts, pending: Binding<Set<Draft.ID>>) -> some View {
        let selected = drafts.drafts.filter { pending.wrappedValue.contains($0.id) }
        let title: String = selected.count == 1
            ? "Delete “\(selected[0].displayTitle ?? "Untitled")”?"
            : "Delete \(selected.count) drafts?"
        let synced = selected.compactMap { $0.remote?.pullRequest?.number }
        return confirmationDialog(
            title,
            isPresented: Binding(get: { !selected.isEmpty }, set: { if !$0 { pending.wrappedValue = [] } }),
            titleVisibility: .visible
        ) {
            Button(selected.count == 1 ? "Delete Draft" : "Delete \(selected.count) Drafts", role: .destructive) {
                let ids = selected.map(\.id)
                Task { for id in ids { await drafts.delete(id) } }
            }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            if selected.count == 1, let pr = synced.first {
                Text("This closes draft PR #\(pr) and deletes its branch.")
            } else if selected.count == 1 {
                Text("It hasn't synced, so it exists only on this device.")
            } else if synced.isEmpty {
                Text("None of them has synced, so they exist only on this device.")
            } else {
                Text("This closes \(synced.map { "#\($0)" }.joined(separator: ", ")) and deletes their branches.")
            }
        }
    }
}

/// "Draft PR #101 · synced 12 sec ago", or what's stopping the sync.
struct DraftStatusBar: View {
    let draft: Draft
    let isSyncing: Bool
    let canSync: Bool
    var publishStatus: PublishStatus?
    let compare: () -> Void
    var publish: () -> Void = {}

    /// What needs a look rather than being routine: a conflict, an error, something blocking sync,
    /// syncing off, or a publish under way.
    var needsAttention: Bool {
        if !canSync || draft.conflict != nil || draft.syncError != nil || draft.syncBlocker != nil { return true }
        if let status = publishStatus, status.stage != .drafting || !status.failingChecks.isEmpty { return true }
        return false
    }

    /// One line for the window's subtitle: "Draft PR #101 · synced 2 min ago · Checks 3/3".
    static func summary(draft: Draft, isSyncing: Bool, canSync: Bool, publishStatus: PublishStatus?) -> Text {
        guard canSync else { return Text("On this device only") }
        if isSyncing { return Text("Syncing…") }
        guard let remote = draft.remote else { return Text("Not synced yet") }
        let name = remote.pullRequest.map { "Draft PR #\($0.number)" } ?? remote.branch
        var checks = ""
        if let status = publishStatus, !status.checks.isEmpty {
            let passed = status.checks.filter { $0.outcome == .success }.count
            checks = " · Checks \(passed)/\(status.checks.count)"
        }
        guard let syncedAt = draft.syncedAt else { return Text("\(name)\(checks)") }
        if draft.isDirty { return Text("\(name) · edited since sync\(checks)") }
        return Text("\(name) · synced \(Text(syncedAt, style: .relative)) ago\(checks)")
    }

    var body: some View {
        HStack(spacing: 6) {
            status
            Spacer(minLength: 0)
            if draft.conflict != nil {
                Button("Compare…", action: compare)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else if let status = publishStatus, status.stage != .drafting || !status.failingChecks.isEmpty {
                Button(action: publish) { StageBadge(stage: status.stage) }
                    .buttonStyle(.plain)
                    .help("Show checks, merge and deploy")
            } else if let status = publishStatus, status.stage == .drafting, !status.checks.isEmpty {
                let passed = status.checks.filter { $0.outcome == .success }.count
                Text("Checks \(passed)/\(status.checks.count)").font(.caption).foregroundStyle(.secondary)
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
            Label(draft.isEdit && draft.remote?.pullRequest == nil
                    ? "This post changed on GitHub since you started editing it. Pick which version to keep."
                    : "This draft changed on another device too. Pick which version to keep.",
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
    @State private var confirmsTheirs = false
    @State private var combined = ""
    @State private var combining = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            Group {
                if let draft = drafts.draft(id), let conflict = draft.conflict {
                    let layout = sizeClass == .compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                    VStack {
                        Toggle("Combine changes manually", isOn: $combining)
                        if combining {
                            Text("Edit the combined version below. Neither version is replaced until you choose Save Combined Version.")
                            TextEditor(text: $combined).font(.system(.body, design: .monospaced))
                            Button("Save Combined Version") {
                                drafts.restoreText(combined, for: id)
                                guard drafts.saveProblems[id] == nil else { return }
                                keepMine()
                            }
                        }
                        layout {
                            version(Self.thisDevice, text: draft.text, other: conflict.text)
                            Divider()
                            version("On GitHub", text: conflict.text, other: draft.text)
                        }
                    }.onAppear { combined = draft.text }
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
                #if os(iOS)
                ToolbarItem(placement: .primaryAction) {
                    Menu("Keep…") {
                        Button("Keep This Device's Version", action: keepMine)
                        Button("Use GitHub's Version", role: .destructive) { confirmsTheirs = true }
                    }
                }
                #else
                // Both choices as buttons, mine the default; GitHub's asks first, since it drops mine.
                ToolbarItem(placement: .destructiveAction) {
                    Button("Use GitHub's Version…") { confirmsTheirs = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep This Mac's Version", action: keepMine)
                }
                #endif
            }
            .confirmationDialog("Use GitHub's version?", isPresented: $confirmsTheirs, titleVisibility: .visible) {
                Button("Use GitHub's Version", role: .destructive, action: useTheirs)
                Button("Cancel", role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
            } message: {
                Text("Your current text will be replaced. Its saved revision remains in Draft History.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 520)
        #endif
    }

    private func keepMine() {
        Task { await drafts.keepMine(id) }
        dismiss()
    }

    private func useTheirs() {
        drafts.useTheirs(id)
        dismiss()
    }

    #if os(macOS)
    private static let thisDevice = "On this Mac"
    #else
    private static let thisDevice = "On this device"
    #endif

    private func version(_ title: String, text: String, other: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding(12)
            let lines = text.components(separatedBy: "\n")
            let otherLines = other.components(separatedBy: "\n")
            let changed = Set(lines.difference(from: otherLines).compactMap { change -> Int? in
                if case .insert(let offset, _, _) = change { return offset }
                return nil
            })
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { index in
                        Text((changed.contains(index) ? "+ " : "  ") + lines[index])
                            .font(.system(.caption, design: .monospaced))  // follows Dynamic Type
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(changed.contains(index) ? Color.orange.opacity(0.18) : Color.clear)
                    }
                }.textSelection(.enabled).padding()
            }
        }
    }
}
