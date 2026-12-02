import EditorKit
import PreviewKit
import SiteKit
import SwiftUI
import SyncEngine

/// One published post: its markdown (read-only until M2) beside the preview, with the inspector.
struct PostDetailView: View {
    let library: Library
    let post: IndexedPost

    enum Pane: String, CaseIterable, Identifiable {
        case markdown = "Markdown"
        case preview = "Preview"
        var id: Self { self }
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    @State private var text: String?
    @State private var loadError: String?
    @State private var pane: Pane = .markdown
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false
    /// Open by default on Mac, where it's a column. On iPad portrait it slides over the post,
    /// so it starts closed there.
    #if os(macOS)
    @AppStorage("showsInspector") private var showsInspectorWide = true
    #else
    @AppStorage("showsInspector") private var showsInspectorWide = false
    #endif
    /// On iPhone the inspector is a sheet, so it starts closed and isn't remembered.
    @State private var showsInspectorCompact = false

    private var isWide: Bool { sizeClass != .compact }

    private var showsInspector: Binding<Bool> {
        isWide ? $showsInspectorWide : $showsInspectorCompact
    }

    var body: some View {
        content
            .navigationTitle(post.title ?? post.slug)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .inspector(isPresented: showsInspector) {
                PostInspector(post: post, parsed: parsedPost)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
            }
            .task(id: post.blobOid) { await load() }
            #if DEBUG
            .onAppear { if DemoMode.startsOnPreview { pane = .preview } }
            #endif
    }

    /// Side by side needs room for two readable columns; below this the panes switch with a picker.
    static let sideBySideMinWidth: CGFloat = 760

    @State private var detailWidth: CGFloat = 0

    private var showsSideBySide: Bool {
        showsPreviewBeside && detailWidth >= Self.sideBySideMinWidth
    }

    private var content: some View {
        loadedContent
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
    }

    @ViewBuilder
    private var loadedContent: some View {
        if let text {
            if showsSideBySide {
                HStack(spacing: 0) {
                    MarkdownTextView(text: text)
                    Divider()
                    preview(text)
                }
            } else {
                VStack(spacing: 0) {
                    Picker("View", selection: $pane) {
                        ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    switch pane {
                    case .markdown: MarkdownTextView(text: text)
                    case .preview: preview(text)
                    }
                }
            }
        } else if let loadError {
            ContentUnavailableView {
                Label("Couldn't Load This Post", systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadError)
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        } else {
            ProgressView()
        }
    }

    @ViewBuilder
    private func preview(_ text: String) -> some View {
        if let parsed = try? Post(parsing: text) {
            let html = PostPage(post: parsed, filename: post.path)
                .document(styles: library.styles, appearance: colorScheme == .dark ? .dark : .light)
            PreviewView(html: html)
                .frame(maxWidth: phoneWidth ? 390 : .infinity)
                .frame(maxWidth: .infinity)
                .background(.background.secondary)
        } else {
            ContentUnavailableView("No Preview", systemImage: "eye.slash",
                                   description: Text("This file has no front matter."))
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            if isWide {
                Toggle(isOn: $showsPreviewBeside) {
                    Label("Preview", systemImage: "rectangle.split.2x1")
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .help("Show the preview beside the markdown when there's room (⌘⌥P)")
            }
            Toggle(isOn: $phoneWidth) {
                Label("Phone Width", systemImage: "iphone")
            }
            .help("Preview at iPhone width")
            Button("Open on tomarra.com", systemImage: "safari") {
                openURL(Site.url.appending(path: String(post.permalink.dropFirst())))
            }
            Toggle(isOn: showsInspector) {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }

    private var parsedPost: Post? {
        text.flatMap { try? Post(parsing: $0) }
    }

    private func load() async {
        loadError = nil
        do {
            text = try await library.text(of: post)
        } catch {
            loadError = Session.describe(error)
        }
    }
}

/// Front matter as fields. Read-only in M1; the same layout becomes editable in M2.
struct PostInspector: View {
    let post: IndexedPost
    let parsed: Post?

    var body: some View {
        Form {
            Section("Post details") {
                LabeledContent("Type", value: typeName)
                LabeledContent("Date", value: post.date.formattedShort)
                LabeledContent("URL slug") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(post.slug).textSelection(.enabled)
                        Text("Locked: the post is live").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let link = post.linkURL {
                    LabeledContent("Link") {
                        Link(link, destination: URL(string: link) ?? Site.url).lineLimit(1).truncationMode(.middle)
                    }
                }
            }

            if post.postLayout != .linkPost {
                Section {
                    Text(post.description ?? "No description")
                        .foregroundStyle(post.description == nil ? .secondary : .primary)
                        .textSelection(.enabled)
                } header: {
                    Text("Description")
                } footer: {
                    let count = post.description?.count ?? 0
                    Text("\(count) / 160")
                        .foregroundStyle(count > 160 ? .orange : .secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            Section("Tags") {
                if post.tags.isEmpty {
                    Text("No tags").foregroundStyle(.secondary)
                } else {
                    Text(post.tags.joined(separator: "  ·  "))
                }
            }

            if let image = post.image {
                Section("Hero image") {
                    AsyncImage(url: Site.url.appending(path: "images/posts/\(image)")) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit().clipShape(.rect(cornerRadius: 8))
                        } else {
                            Rectangle().fill(.quaternary).frame(height: 120).clipShape(.rect(cornerRadius: 8))
                        }
                    }
                    Text(image).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }

            Section("On the site") {
                LabeledContent("Read time", value: "\(post.readMinutes) min")
                LabeledContent("Words", value: post.wordCount.formatted())
                LabeledContent("Path") { Text(post.permalink).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
            }
        }
        .formStyle(.grouped)
    }

    private var typeName: String {
        switch post.postLayout {
        case .post: "Post"
        case .linkPost: "Link"
        case .micro: "Note"
        case .other(let name): name
        }
    }
}
