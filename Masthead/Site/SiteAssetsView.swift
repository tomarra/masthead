import SwiftUI
import UniformTypeIdentifiers
import GitHubKit
import MediaKit
import SiteKit
import SyncEngine

struct SiteAssetsView: View {
    let maintenance: SiteMaintenance
    let drafts: Drafts
    @State private var inventory: SiteAssetInventory?
    @State private var search = ""
    @State private var onlyUnused = false
    @State private var selected: Set<String> = []
    @State private var target = "images/headshot.webp"
    @State private var importing = false
    @State private var pending: [FileAddition] = []
    @State private var deleting: [String] = []
    @State private var reviewing = false
    @State private var busy = false
    @State private var problem: String?
    @State private var reusePath = ""
    @State private var reuseDraft: UUID?
    @State private var alt = ""
    @State private var previewData: Data?
    @State private var previewProblem: String?

    var body: some View {
        VStack {
            if let problem { Text(problem).foregroundStyle(.red).padding() }
            TextField("Search images", text: $search).textFieldStyle(.roundedBorder)
            Toggle("Only images with no literal reference found", isOn: $onlyUnused)
            Text("The scan includes posts, pages, configuration and templates. Dynamic references may be missed. Check candidates before deleting.").font(.caption)
            List(selection: $selected) {
                ForEach(visible, id: \.path) { asset in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(asset.name)
                            Text(inventory?.referenced.contains(asset.path) == true ? "Referenced" : "Possibly unused").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Preview / Reuse") { reusePath = asset.path; alt = "" }
                    }.tag(asset.path)
                }
            }
            HStack {
                Button("Refresh Library") { Task { await load() } }.disabled(busy)
                Button("Review Deletion…", role: .destructive) {
                    pending = []; deleting = selected.sorted(); reviewing = true
                }.disabled(selected.isEmpty || inventory == nil || busy)
            }
            Divider()
            Picker("Replace asset", selection: $target) {
                Text("Headshot").tag("images/headshot.webp")
                Text("Resume PDF").tag("assets/Tom_Arra_Resume.pdf")
            }
            Button("Choose Replacement…") { importing = true }.disabled(inventory == nil || busy)
            NavigationLink("Maintenance Pull Request") {
                ChorePullRequestView(maintenance: maintenance, addWord: { await maintenance.dictionary.add($0) })
            }
        }
        .padding()
        // Fill the column so loading or an error never changes the split view's layout: NSToolbar
        // throws when its items are re-laid out inside a layout pass.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay { if busy { ProgressView() } }
        .navigationTitle("Images and Assets")
        #if os(iOS)
        .toolbar { EditButton() }
        #endif
        .task { await load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: target.hasSuffix(".pdf") ? [.pdf] : [.image]) { result in
            Task { await importFile(result) }
        }
        .sheet(isPresented: $reviewing) { review }
        .sheet(isPresented: Binding(get: { !reusePath.isEmpty }, set: { if !$0 { reusePath = "" } })) { reuse }
    }

    private var visible: [TreeEntry] {
        (inventory?.images ?? []).filter {
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) && (!onlyUnused || inventory?.referenced.contains($0.path) != true)
        }
    }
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
    private var review: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                if let problem { Text(problem).foregroundStyle(.red) }
                ForEach(pending, id: \.path) { item in Text("Replace \(item.path) (\(item.contents.count) bytes)") }
                ForEach(deleting, id: \.self) { path in
                    VStack(alignment: .leading) {
                        Text("Delete \(path)").foregroundStyle(.red)
                        if inventory?.referenced.contains(path) == true {
                            Text("Still referenced on the site; deleting it will break those pages.").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                Text("These changes are committed to a maintenance PR. The live site changes only when that PR is merged.")
                Button("Commit Reviewed Changes") {
                    guard let inventory else { return }
                    busy = true
                    Task {
                        if await maintenance.applyAssets(additions: pending, deletions: deleting, expectedHead: inventory.head) {
                            reviewing = false; await load()
                        } else { problem = maintenance.problem }
                        busy = false
                    }
                }.disabled(busy)
            }.padding()
            .navigationTitle("Review Asset Changes")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reviewing = false }.disabled(busy) } }
        }
        #if os(macOS)
        .frame(minWidth: 600, minHeight: 300)
        #endif
    }
    private var reuse: some View {
        NavigationStack {
            Form {
                Text(reusePath)
                if let previewData {
                    #if os(macOS)
                    if let image = NSImage(data: previewData) { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 240) }
                    #else
                    if let image = UIImage(data: previewData) { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 240) }
                    #endif
                }
                if let previewProblem { Text(previewProblem).foregroundStyle(.red) }
                if let problem { Text(problem).foregroundStyle(.red) }
                TextField("Alt text", text: $alt)
                Picker("Draft", selection: $reuseDraft) {
                    Text("Choose a draft").tag(UUID?.none)
                    ForEach(drafts.drafts.filter { !$0.isMerged }) { draft in
                        Text(draft.displayTitle ?? "Untitled").tag(Optional(draft.id))
                    }
                }
                Button("Add to Draft") {
                    guard let id = reuseDraft, let draft = drafts.draft(id), !draft.isMerged else { return }
                    let name = String(reusePath.dropFirst("images/posts/".count))
                    drafts.setText(draft.text + "\n\n" + PostImage.markdown(filename: name, alt: alt, caption: "") + "\n", for: id)
                    drafts.flushSaves()
                    if let error = drafts.saveProblems[id] { problem = error } else { reusePath = "" }
                }.disabled(reuseDraft == nil || alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("Reuse Image")
            .task(id: reusePath) {
                previewData = nil; previewProblem = nil
                guard let client = maintenance.remote as? GitHubClient,
                      let asset = inventory?.images.first(where: { $0.path == reusePath }) else { return }
                do { previewData = try await client.binaryBlob(oid: asset.oid) }
                catch { previewProblem = error.localizedDescription }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reusePath = "" } } }
        }
        #if os(macOS)
        .frame(minWidth: 500, minHeight: 300)
        #endif
    }
}
