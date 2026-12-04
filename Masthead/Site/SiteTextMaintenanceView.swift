import EditorKit
import SwiftUI
import SiteKit
import SyncEngine

/// Site › Manage Site › Tags, Pages or Settings: one screen per page, picked in the content column.
/// `MainView` puts it in the detail column's `NavigationStack`; it adds none of its own.
struct SiteTextMaintenanceView: View {
    let maintenance: SiteMaintenance
    /// `.tags`, `.pages` or `.settings`.
    let page: ManageSitePage

    @State private var files: [String: String] = [:]
    @State private var selected = ""
    @State private var replacement = ""
    @State private var pageText = ""
    @State private var settings: [String: String] = [:]
    @State private var social: [SiteConfiguration.SocialLink] = []
    @State private var before: [String: String] = [:]
    @State private var after: [String: String] = [:]
    @State private var reviewing = false
    @State private var showsPullRequest = false
    @State private var working = false
    @State private var problem: String?
    @State private var loadedPage: ManageSitePage?

    private var hasLoaded: Bool { loadedPage == page }

    var body: some View {
        content
            // Fill the column so loading, an error or the form appearing never changes the split view's
            // layout: NSToolbar throws when its items are re-laid out inside a layout pass.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay {
                if working, !hasLoaded { ProgressView("Loading \(page.rawValue.lowercased())…") }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let problem { Banner(text: problem, systemImage: "exclamationmark.triangle", tint: .red) }
            }
            .navigationTitle(page.rawValue)
            // The same items in every state; only whether they're enabled changes.
            .toolbar {
                ToolbarItem {
                    Button("Pull Request", systemImage: "arrow.triangle.pull") { showsPullRequest = true }
                        .badge(maintenance.hasOpenPullRequest ? 1 : 0)
                        .help("The maintenance pull request these edits go to")
                }
                ToolbarItem {
                    Button("Reload", systemImage: "arrow.clockwise") { Task { await load() } }
                        .disabled(working)
                        .help("Reload from the maintenance pull request (⌘R)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Review Changes…", systemImage: "checkmark.circle") { prepare() }
                        .disabled(working || !hasLoaded)
                }
            }
            .focusedSceneValue(\.refreshAction, working ? nil : MenuAction { Task { await load() } })
            .task(id: page) { await load() }
            .onChange(of: selected) { _, path in
                if page == .pages { pageText = files[path] ?? "" }
            }
            .sheet(isPresented: $reviewing) { review }
            .maintenancePullRequestSheet(isPresented: $showsPullRequest, maintenance: maintenance)
    }

    @ViewBuilder
    private var content: some View {
        if hasLoaded {
            switch page {
            case .tags: tagsForm
            case .pages: pagesEditor
            default: settingsForm
            }
        }
    }

    // MARK: Tags

    private var tagsForm: some View {
        let counts = Tags.counts(in: files.values.compactMap { try? Post(parsing: $0) })
        return Form {
            Section {
                Picker("Tag", selection: $selected) {
                    Text("Choose a tag").tag("")
                    ForEach(counts, id: \.tag) { item in
                        Text("\(item.tag) — \(item.count) post\(item.count == 1 ? " (one-off)" : "s")").tag(item.tag)
                    }
                }
                TextField("Rename to", text: $replacement, prompt: Text("New or existing tag"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            } header: {
                Text("Rename or Merge a Tag")
            } footer: {
                Text("Choosing an existing tag merges the two without duplicating it on any post.")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Pages

    private var pagesEditor: some View {
        Group {
            if selected.isEmpty {
                ContentUnavailableView("No Page Selected", systemImage: "doc.richtext",
                                       description: Text("Choose a page to edit its markdown."))
            } else {
                MarkdownEditor(text: $pageText, mode: .markdown)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Page", selection: $selected) {
                Text("Choose a page").tag("")
                ForEach(files.keys.sorted(), id: \.self) { Text($0).tag($0) }
            }
            .fixedSize()
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        }
    }

    // MARK: Settings

    private var settingsForm: some View {
        Form {
            Section("Site") {
                field("title")
                field("description")
            }
            Section("Home Page") {
                field("hero.hero__title")
                field("hero.hero__description")
                field("hero.hero__image")
            }
            Section("Posts") {
                field("paginate")
            }
            Section {
                ForEach($social) { $item in
                    VStack(alignment: .leading) {
                        TextField("Label", text: $item.label)
                        TextField("Icon", text: $item.icon, prompt: Text("Font Awesome class"))
                        TextField("URL", text: $item.link)
                    }
                    .contextMenu { socialActions(item) }
                    #if os(iOS)
                    .swipeActions { socialActions(item) }
                    #endif
                }
                .onMove { social.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { social.remove(atOffsets: $0) }
                Button("Add Social Link", systemImage: "plus") { social.append(.init()) }
            } header: {
                Text("Social Links")
            } footer: {
                Text("Drag to reorder.")
            }
        }
        .formStyle(.grouped)
        .autocorrectionDisabled()
    }

    private func field(_ key: String) -> some View {
        TextField(label(key), text: Binding(get: { settings[key] ?? "" }, set: { settings[key] = $0 }))
    }

    @ViewBuilder
    private func socialActions(_ item: SiteConfiguration.SocialLink) -> some View {
        Button("Move Up", systemImage: "arrow.up") {
            if let index = social.firstIndex(where: { $0.id == item.id }), index > 0 { social.swapAt(index, index - 1) }
        }
        .disabled(social.first?.id == item.id)
        Button("Remove", systemImage: "trash", role: .destructive) { social.removeAll { $0.id == item.id } }
    }

    private func label(_ field: String) -> String {
        switch field {
        case "title": "Title"
        case "description": "Description"
        case "hero.hero__title": "Hero title"
        case "hero.hero__description": "Hero text"
        case "hero.hero__image": "Hero image path"
        default: "Posts per page (1–100)"
        }
    }

    // MARK: Loading and committing

    private func load() async {
        guard let chores = maintenance.chores, let source = maintenance.source else { problem = "Sign in to manage the site."; return }
        let requested = page
        working = true
        defer { working = false }
        do {
            let pr = try await chores.openPullRequest()
            let paths: [String]
            if requested == .settings { paths = ["_config.yml"] }
            else {
                let folder = requested == .tags ? "_posts" : "_pages"
                paths = try await source.tree(ref: pr?.headSHA ?? Site.defaultBranch, path: folder)?.entries
                    .filter { $0.type == "blob" && ($0.name.hasSuffix(".md") || $0.name.hasSuffix(".markdown")) }.map(\.path) ?? []
            }
            let read = try await chores.read(paths, pullRequest: pr)
            guard page == requested, !Task.isCancelled else { return }
            files = read; selected = ""; pageText = ""; replacement = ""
            if requested == .settings {
                let config = try SiteConfiguration(text: read["_config.yml"] ?? "")
                settings = Dictionary(uniqueKeysWithValues: SiteConfiguration.fields.map { ($0, config.value($0)) })
                social = try config.socialLinks()
            }
            loadedPage = requested
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func prepare() {
        do {
            switch page {
            case .tags:
                after = try TagMaintenance.rename(selected, to: replacement, files: files)
            case .pages:
                guard let original = files[selected] else { throw CocoaError(.fileReadNoSuchFile) }
                _ = try Post(parsing: pageText)
                after = original == pageText ? [:] : [selected: pageText]
            default:
                var config = try SiteConfiguration(text: files["_config.yml"] ?? "")
                for field in SiteConfiguration.fields { try config.set(settings[field] ?? "", for: field) }
                try config.setSocialLinks(social)
                after = config.text == files["_config.yml"] ? [:] : ["_config.yml": config.text]
            }
            guard !after.isEmpty else { problem = "No changes to commit."; return }
            before = files.filter { after[$0.key] != nil }
            problem = nil; reviewing = true
        } catch { problem = error.localizedDescription }
    }

    private func commit() {
        working = true
        let edit = SiteChores.Edit.reviewed(before: before, after: after, title: "chore: update site \(page.rawValue.lowercased())")
        Task {
            if await maintenance.apply(edit) { reviewing = false; await load() }
            else { problem = maintenance.problem }
            working = false
        }
    }

    private var review: some View {
        NavigationStack {
            List {
                Section {
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                } footer: {
                    Text("\(after.count) file\(after.count == 1 ? "" : "s") will change on the maintenance pull request. The live site changes only when it's merged.")
                }
                ForEach(after.keys.sorted(), id: \.self) { path in
                    Section(path) {
                        Text(diff(before[path] ?? "", after[path] ?? ""))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Review Changes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reviewing = false }.disabled(working) }
                ToolbarItem(placement: .confirmationAction) { Button("Commit to PR", action: commit).disabled(working) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 700, minHeight: 500)
        #endif
    }

    private func diff(_ old: String, _ new: String) -> String {
        new.components(separatedBy: "\n").difference(from: old.components(separatedBy: "\n")).map {
            switch $0 {
            case .remove(let offset, let line, _): "− \(offset + 1): \(line)"
            case .insert(let offset, let line, _): "+ \(offset + 1): \(line)"
            }
        }.joined(separator: "\n")
    }
}
