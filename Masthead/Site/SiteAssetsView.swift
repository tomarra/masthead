import EditorKit
import SwiftUI
import UniformTypeIdentifiers
import GitHubKit
import MediaKit
import SiteKit
import SyncEngine

/// Site › Manage Site › Images and Assets: the site's images, searchable, with reuse in a draft,
/// deletion and replacing the headshot or résumé. Changes go to the maintenance PR after a review.
/// `MainView` puts it in the detail column's `NavigationStack`; it adds none of its own.
struct SiteAssetsView: View {
    let maintenance: SiteMaintenance
    let drafts: Drafts

    /// The files Replace can swap out, by path.
    private static let replaceable = [("Headshot", "images/headshot.webp"), ("Résumé PDF", "assets/Tom_Arra_Resume.pdf")]

    @State private var inventory: SiteAssetInventory?
    @State private var search = ""
    @State private var onlyUnused = false
    @State private var selected: Set<String> = []
    @State private var target = "images/headshot.webp"
    @State private var importing = false
    @State private var pending: [FileAddition] = []
    @State private var deleting: [String] = []
    @State private var reviewing = false
    @State private var showsPullRequest = false
    @State private var busy = false
    @State private var problem: String?
    @State private var reusePath = ""
    @State private var reuseDraft: UUID?
    @State private var alt = ""
    @State private var previewData: Data?
    @State private var previewProblem: String?
    @State private var reuseProblem: String?

    var body: some View {
        let assets = visible
        List(selection: $selected) {
            Section {
                ForEach(assets, id: \.path) { asset in
                    AssetRow(name: asset.name, isReferenced: inventory?.referenced.contains(asset.path) == true)
                        .tag(asset.path)
                }
            } header: {
                if let inventory {
                    Text(assets.count == inventory.images.count ? "\(assets.count) images" : "\(assets.count) of \(inventory.images.count) images")
                }
            } footer: {
                Text("The scan includes posts, pages, configuration and templates. Dynamic references may be missed, so check candidates before deleting.")
            }
        }
        .contextMenu(forSelectionType: String.self) { paths in
            if paths.count == 1, let path = paths.first {
                Button("Preview and Reuse…", systemImage: "photo") { openReuse(path) }
            }
            Button("Delete…", systemImage: "trash", role: .destructive) { reviewDeletion(of: paths) }
                .disabled(inventory == nil || busy)
        } primaryAction: { paths in
            if paths.count == 1, let path = paths.first { openReuse(path) }
        }
        // Fill the column so loading or an error never changes the split view's layout: NSToolbar
        // throws when its items are re-laid out inside a layout pass.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            if inventory == nil, busy {
                ProgressView("Loading images…")
            } else if inventory != nil, assets.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("No Images", systemImage: "photo.on.rectangle",
                                           description: Text(onlyUnused ? "Every image has a reference on the site." : "The site has no images yet."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let problem { Banner(text: problem, systemImage: "exclamationmark.triangle", tint: .red) }
        }
        .searchable(text: $search, prompt: "Search images")
        .navigationTitle("Images and Assets")
        // The same items in every state; only whether they're enabled changes.
        .toolbar {
            #if os(iOS)
            ToolbarItem { EditButton() }
            #endif
            ToolbarItem {
                Toggle("Possibly Unused", systemImage: "line.3.horizontal.decrease.circle", isOn: $onlyUnused)
                    .help("Show only images with no literal reference on the site")
            }
            ToolbarItem {
                Button("Pull Request", systemImage: "arrow.triangle.pull") { showsPullRequest = true }
                    .badge(maintenance.hasOpenPullRequest ? 1 : 0)
                    .help("The maintenance pull request these changes go to")
            }
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                    .disabled(busy)
                    .help("Reload the image library (⌘R)")
            }
            ToolbarItem {
                Menu("Replace", systemImage: "arrow.triangle.2.circlepath") {
                    ForEach(Self.replaceable, id: \.1) { name, path in
                        Button("\(name)…") { target = path; importing = true }
                    }
                }
                .disabled(inventory == nil || busy)
                .help("Replace the headshot or résumé")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Delete…", systemImage: "trash", role: .destructive) { reviewDeletion(of: selected) }
                    .disabled(selected.isEmpty || inventory == nil || busy)
                    .help("Review deleting the selected images")
            }
        }
        .focusedSceneValue(\.refreshAction, busy ? nil : MenuAction { Task { await load() } })
        .task { await load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: target.hasSuffix(".pdf") ? [.pdf] : [.image]) { result in
            Task { await importFile(result) }
        }
        .sheet(isPresented: $reviewing) { review }
        .sheet(isPresented: Binding(get: { !reusePath.isEmpty }, set: { if !$0 { reusePath = "" } })) { reuse }
        .maintenancePullRequestSheet(isPresented: $showsPullRequest, maintenance: maintenance)
    }

    private var visible: [TreeEntry] {
        (inventory?.images ?? []).filter {
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) && (!onlyUnused || inventory?.referenced.contains($0.path) != true)
        }
    }

    private func openReuse(_ path: String) {
        alt = ""
        reuseProblem = nil
        reusePath = path
    }

    private func reviewDeletion(of paths: Set<String>) {
        guard !paths.isEmpty else { return }
        pending = []
        deleting = paths.sorted()
        reviewing = true
    }

    // MARK: Loading and committing

    private func load() async {
        guard let source = maintenance.source, let remote = maintenance.remote, let chores = maintenance.chores else { return }
        busy = true
        defer { busy = false }
        do {
            let pr = try await chores.openPullRequest()
            let head = try await remote.branchHead(pr?.headRef ?? Site.defaultBranch)
            inventory = try await SiteAssetInventory.load(source: source, head: head)
            selected = []; problem = nil
        } catch { inventory = nil; problem = error.localizedDescription }
    }

    private func importFile(_ result: Result<URL, Error>) async {
        busy = true
        defer { busy = false }
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let path = target
            let bytes: Data
            if path.hasSuffix(".pdf") {
                guard data.starts(with: Data("%PDF-".utf8)), data.count <= 20_000_000 else { throw SiteChores.AssetProblem.invalidData }
                bytes = data
            } else {
                let edge = Preferences.imageMaxLongEdge
                bytes = try await Task.detached { try ImagePipeline.process(data, maxLongEdge: edge).webPData }.value
            }
            pending = [FileAddition(path: path, contents: bytes)]; deleting = []; reviewing = true
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func commit() {
        guard let inventory else { return }
        busy = true
        Task {
            if await maintenance.applyAssets(additions: pending, deletions: deleting, expectedHead: inventory.head) {
                reviewing = false; await load()
            } else { problem = maintenance.problem }
            busy = false
        }
    }

    // MARK: Sheets

    private var review: some View {
        NavigationStack {
            List {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                if !pending.isEmpty {
                    Section("Replace") {
                        ForEach(pending, id: \.path) { item in
                            LabeledContent(item.path, value: item.contents.count.formatted(.byteCount(style: .file)))
                        }
                    }
                }
                if !deleting.isEmpty {
                    Section("Delete") {
                        ForEach(deleting, id: \.self) { path in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(path)
                                if inventory?.referenced.contains(path) == true {
                                    Label("Still referenced on the site; deleting it breaks those pages.", systemImage: "exclamationmark.triangle")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                Section {
                } footer: {
                    Text("These changes are committed to the maintenance pull request. The live site changes only when it's merged.")
                }
            }
            .navigationTitle("Review Asset Changes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reviewing = false }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(deleting.isEmpty ? "Commit to PR" : "Delete", role: deleting.isEmpty ? nil : .destructive, action: commit)
                        .disabled(busy)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 600, minHeight: 300)
        #endif
    }

    private var reuse: some View {
        NavigationStack {
            Form {
                Section {
                    Group {
                        if let previewData, let image = Self.image(previewData) {
                            image.resizable().scaledToFit()
                        } else if let previewProblem {
                            Label(previewProblem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 240)
                } footer: {
                    Text(reusePath).textSelection(.enabled)
                }
                Section {
                    TextField("Alt text", text: $alt)
                    Picker("Draft", selection: $reuseDraft) {
                        Text("Choose a draft").tag(UUID?.none)
                        ForEach(drafts.drafts.filter { !$0.isMerged }) { draft in
                            Text(draft.displayTitle ?? "Untitled").tag(Optional(draft.id))
                        }
                    }
                } footer: {
                    if let reuseProblem { Text(reuseProblem).foregroundStyle(.red) }
                    else { Text("Adds the image to the end of the draft.") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Reuse Image")
            .task(id: reusePath) {
                previewData = nil; previewProblem = nil
                guard let client = maintenance.remote as? GitHubClient,
                      let asset = inventory?.images.first(where: { $0.path == reusePath }) else { return }
                do { previewData = try await client.binaryBlob(oid: asset.oid) }
                catch { previewProblem = error.localizedDescription }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reusePath = "" } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to Draft", action: addToDraft)
                        .disabled(reuseDraft == nil || alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 420)
        #endif
    }

    private func addToDraft() {
        guard let id = reuseDraft, let draft = drafts.draft(id), !draft.isMerged else { return }
        let name = String(reusePath.dropFirst("images/posts/".count))
        let block = PostImage.markdown(filename: name, alt: alt, caption: "")
        drafts.setText(MarkdownEditorProxy.appendingBlock(block, to: draft.text), for: id)
        drafts.flushSaves()
        if let error = drafts.saveProblems[id] { reuseProblem = error } else { reusePath = "" }
    }

    private static func image(_ data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map(Image.init(nsImage:))
        #else
        UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }
}

private struct AssetRow: View {
    let name: String
    let isReferenced: Bool

    var body: some View {
        HStack {
            Label(name, systemImage: "photo")
            Spacer()
            if !isReferenced {
                Text("Possibly unused")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .foregroundStyle(.orange)
                    .background(.orange.opacity(0.12), in: .capsule)
            }
        }
    }
}
