import EditorKit
import SwiftUI
import SiteKit
import SyncEngine

/// Site › Manage Site › Tags, Pages or Settings: one screen per mode, picked in the content column.
/// `MainView` puts it in the detail column's `NavigationStack`; it adds none of its own.
struct SiteTextMaintenanceView: View {
    let maintenance: SiteMaintenance
    /// "Tags", "Pages" or "Settings".
    let mode: String
    @State private var files: [String: String] = [:]
    @State private var selected = ""
    @State private var replacement = ""
    @State private var pageText = ""
    @State private var settings: [String: String] = [:]
    @State private var social: [SiteConfiguration.SocialLink] = []
    @State private var before: [String: String] = [:]
    @State private var after: [String: String] = [:]
    @State private var reviewing = false
    @State private var working = false
    @State private var problem: String?
    @State private var loadedMode = ""

    var body: some View {
        VStack {
            if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
            if loadedMode == mode {
                if mode == "Tags" { tagsForm }
                else if mode == "Pages" { pagesForm }
                else { settingsForm }
            }
            HStack {
                Button("Reload") { Task { await load() } }.disabled(working)
                Button("Review Changes…") { prepare() }.disabled(working || loadedMode != mode)
            }
            NavigationLink("Maintenance Pull Request") {
                ChorePullRequestView(maintenance: maintenance, addWord: { await maintenance.dictionary.add($0) })
            }
        }
        .padding()
        // Fill the column so loading, an error or the form appearing never changes the split view's
        // layout: NSToolbar throws when its items are re-laid out inside a layout pass.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay { if working { ProgressView() } }
        .navigationTitle(mode)
        .task(id: mode) { await load() }
        .sheet(isPresented: $reviewing) { review }
    }

    private var tagsForm: some View {
        let posts = files.values.compactMap { try? Post(parsing: $0) }
        let counts = Tags.counts(in: posts)
        return Form {
            Picker("Tag to rename or merge", selection: $selected) {
                Text("Choose a tag").tag("")
                ForEach(counts, id: \.tag) { item in
                    Text("\(item.tag) — \(item.count) post\(item.count == 1 ? " (one-off)" : "s")").tag(item.tag)
                }
            }
            TextField("New or existing tag", text: $replacement)
            Text("Choosing an existing tag merges the two tags without duplicating it on any post.")
        }
    }

    private var pagesForm: some View {
        VStack {
            Picker("Page", selection: $selected) {
                Text("Choose a page").tag("")
                ForEach(files.keys.sorted(), id: \.self) { Text($0).tag($0) }
            }.onChange(of: selected) { _, path in pageText = files[path] ?? "" }
            MarkdownEditor(text: $pageText, mode: .markdown)
        }
    }

    private var settingsForm: some View {
        Form {
            ForEach(SiteConfiguration.fields, id: \.self) { field in
                TextField(label(field), text: Binding(get: { settings[field] ?? "" }, set: { settings[field] = $0 }))
            }
            Section("Social links") {
                ForEach($social) { $item in
                    VStack {
                        TextField("Label", text: $item.label)
                        TextField("Icon (Font Awesome class)", text: $item.icon)
                        TextField("URL", text: $item.link)
                        HStack {
                            Button("Move Up") {
                                if let index = social.firstIndex(where: { $0.id == item.id }), index > 0 { social.swapAt(index, index - 1) }
                            }
                            Button("Remove", role: .destructive) { social.removeAll { $0.id == item.id } }
                        }
                    }
                }
                Button("Add Social Link") { social.append(.init()) }
            }
        }
    }

    private func label(_ field: String) -> String {
        switch field {
        case "title": "Site title"
        case "description": "Site description"
        case "hero.hero__title": "Hero title"
        case "hero.hero__description": "Hero text"
        case "hero.hero__image": "Hero image path"
        default: "Posts per page (1–100)"
        }
    }

    private func load() async {
        guard let chores = maintenance.chores, let source = maintenance.source else { problem = "Sign in to manage the site."; return }
        let requestedMode = mode
        working = true
        defer { working = false }
        do {
            let pr = try await chores.openPullRequest()
            let paths: [String]
            if requestedMode == "Settings" { paths = ["_config.yml"] }
            else {
                let folder = requestedMode == "Tags" ? "_posts" : "_pages"
                paths = try await source.tree(ref: pr?.headSHA ?? Site.defaultBranch, path: folder)?.entries
                    .filter { $0.type == "blob" && ($0.name.hasSuffix(".md") || $0.name.hasSuffix(".markdown")) }.map(\.path) ?? []
            }
            let read = try await chores.read(paths, pullRequest: pr)
            guard mode == requestedMode, !Task.isCancelled else { return }
            files = read; selected = ""; pageText = ""; replacement = ""
            if requestedMode == "Settings" {
                let config = try SiteConfiguration(text: read["_config.yml"] ?? "")
                settings = Dictionary(uniqueKeysWithValues: SiteConfiguration.fields.map { ($0, config.value($0)) })
                social = try config.socialLinks()
            }
            loadedMode = requestedMode
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func prepare() {
        do {
            if mode == "Tags" { after = try TagMaintenance.rename(selected, to: replacement, files: files) }
            else if mode == "Pages" {
                guard let original = files[selected] else { throw CocoaError(.fileReadNoSuchFile) }
                _ = try Post(parsing: pageText)
                after = original == pageText ? [:] : [selected: pageText]
            } else {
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

    private var review: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading) {
                    Text("\(after.count) file(s) will change on the maintenance PR.")
                    if let problem { Text(problem).foregroundStyle(.red) }
                    ForEach(after.keys.sorted(), id: \.self) { path in
                        Text(path).font(.headline)
                        Text(diff(before[path] ?? "", after[path] ?? "")).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }.padding()
            }
            .navigationTitle("Review Changes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reviewing = false }.disabled(working) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Commit to PR") {
                        working = true
                        let edit = SiteChores.Edit.reviewed(before: before, after: after, title: "chore: update site \(mode.lowercased())")
                        Task {
                            if await maintenance.apply(edit) { reviewing = false; await load() }
                            else { problem = maintenance.problem }
                            working = false
                        }
                    }.disabled(working)
                }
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
