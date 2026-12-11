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
    /// The settings as loaded, to tell whether the form has unsaved edits.
    @State private var loadedSettings: [String: String] = [:]
    @State private var loadedSocial: [SiteConfiguration.SocialLink] = []
    @State private var confirmsReload = false

    private var hasLoaded: Bool { loadedPage == page }

    private var hasUnsavedEdits: Bool {
        guard hasLoaded else { return false }
        switch page {
        case .pages: return !maintenance.pageEdits.isEmpty
        case .settings: return settingsChanged
        default: return false
        }
    }

    private var settingsChanged: Bool {
        settings != loadedSettings || Self.fields(of: social) != Self.fields(of: loadedSocial)
    }

    private static func fields(of links: [SiteConfiguration.SocialLink]) -> [[String]] {
        links.map { [$0.icon, $0.label, $0.link] }
    }

    private func reload() {
        if hasUnsavedEdits { confirmsReload = true } else { Task { await load() } }
    }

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
                    Button("Reload", systemImage: "arrow.clockwise") { reload() }
                        .disabled(working)
                        .help("Reload from the maintenance pull request (⌘R)")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Review Changes…", systemImage: "checkmark.circle") { prepare() }
                        .disabled(working || !hasLoaded)
                }
            }
            .focusedSceneValue(\.refreshAction, working ? nil : MenuAction { reload() })
            .task(id: page) { await load() }
            .onDisappear { stashSettingsEdits() }
            .onChange(of: selected) { _, path in
                if page == .pages { pageText = maintenance.pageEdits[path] ?? files[path] ?? "" }
            }
            .onChange(of: pageText) { _, text in
                guard page == .pages, hasLoaded, !selected.isEmpty, let original = files[selected] else { return }
                maintenance.pageEdits[selected] = text == original ? nil : text
            }
            .confirmationDialog("Discard unsaved edits?", isPresented: $confirmsReload, titleVisibility: .visible) {
                Button("Discard and Reload", role: .destructive) { Task { await load(discarding: true) } }
            } message: {
                Text(page == .pages
                     ? "Edits to \(maintenance.pageEdits.count == 1 ? "1 page" : "\(maintenance.pageEdits.count) pages") haven't been committed to the maintenance pull request."
                     : "Your settings changes haven't been committed to the maintenance pull request.")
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
                ForEach(files.keys.sorted(), id: \.self) { path in
                    Text(maintenance.pageEdits[path] == nil ? path : "\(path) (edited)").tag(path)
                }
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

    private func stashSettingsEdits() {
        if loadedPage == .settings, settingsChanged, let base = files["_config.yml"] {
            maintenance.settingsEdits = .init(base: base, settings: settings, social: social)
        } else if loadedPage == .settings {
            maintenance.settingsEdits = nil
        }
    }

    /// `discarding`: drop this screen's unsaved edits instead of keeping them over the reload.
    private func load(discarding: Bool = false) async {
        guard let chores = maintenance.chores, let source = maintenance.source, let remote = maintenance.remote else {
            problem = "Sign in to manage the site."
            return
        }
        let requested = page
        if discarding {
            if requested == .pages { maintenance.pageEdits = [:] }
            if requested == .settings { maintenance.settingsEdits = nil }
        } else {
            stashSettingsEdits()
        }
        working = true
        defer { working = false }
        do {
            let pr = try await chores.openPullRequest()
            let read: [String: String]
            if requested == .settings {
                read = try await chores.read(["_config.yml"], pullRequest: pr)
            } else {
                let head = try await remote.branchHead(pr?.headRef ?? Site.defaultBranch)
                let folder = requested == .tags ? "_posts" : "_pages"
                let entries = try await source.tree(ref: head, path: folder)?.entries
                    .filter { $0.type == "blob" && ($0.name.hasSuffix(".md") || $0.name.hasSuffix(".markdown")) } ?? []
                let blobs = entries.isEmpty ? [:] : try await source.blobs(oids: entries.map(\.oid), batchSize: 50)
                read = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
                    blobs[entry.oid]?.text.map { (entry.path, $0) }
                })
            }
            guard page == requested, !Task.isCancelled else { return }
            files = read; selected = ""; pageText = ""; replacement = ""
            if requested == .settings {
                let config = try SiteConfiguration(text: read["_config.yml"] ?? "")
                loadedSettings = Dictionary(uniqueKeysWithValues: SiteConfiguration.fields.map { ($0, config.value($0)) })
                loadedSocial = try config.socialLinks()
                settings = loadedSettings
                social = loadedSocial
                // Edits made on this same file before leaving Settings come back.
                if let kept = maintenance.settingsEdits, kept.base == read["_config.yml"] {
                    settings = kept.settings
                    social = kept.social
                }
                maintenance.settingsEdits = nil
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
            if await maintenance.apply(edit) {
                reviewing = false
                for path in after.keys { maintenance.pageEdits[path] = nil }
                if page == .settings { maintenance.settingsEdits = nil; loadedSettings = settings; loadedSocial = social }
                await load()
            }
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
