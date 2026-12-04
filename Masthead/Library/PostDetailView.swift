import EditorKit
import PreviewKit
import SiteKit
import SwiftUI
import SyncEngine

/// One published post: its markdown beside the preview, with the inspector. Edit opens it as a draft
/// on an `edit/` branch.
struct PostDetailView: View {
    let library: Library
    let drafts: Drafts
    let post: IndexedPost

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL

    @State private var text: String?
    @State private var loadError: String?
    // Not @State: SwiftUI only installs a DynamicProperty's own @AppStorage and @State when it's a
    // direct property of the view, so wrapped in @State the toggle wrote the setting but never redrew.
    private var inspector = InspectorVisibility()
    @AppStorage(Preferences.editorFontSizeKey) private var fontSize = Preferences.defaultEditorFontSize

    var body: some View {
        content
            .navigationTitle(post.title ?? post.slug)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar(id: "post") {
                ToolbarItem(id: "edit") {
                    Button("Edit", systemImage: "square.and.pencil") { edit() }
                        .disabled(text == nil || !drafts.canSync)
                        .help("Fix a typo or update this post; it opens as a draft with its own PR")
                }
                ToolbarItem(id: "openOnSite") {
                    Button("Open on tomarra.com", systemImage: "safari") { openURL(post.liveURL) }
                        .help("Open the post on tomarra.com")
                }
                ToolbarItem(id: "share") {
                    ShareLink(item: post.liveURL)
                }
                ToolbarItem(id: "preview") {
                    PreviewToggles()
                }
                ToolbarItem(id: "inspector") {
                    InspectorToggle(isPresented: inspector.binding(wide: sizeClass != .compact))
                }
            }
            .focusedSceneValue(\.postActions, PostActions(
                edit: text != nil && drafts.canSync ? { edit() } : nil,
                openOnSite: { openURL(post.liveURL) },
                copyLink: { Pasteboard.copy(post.liveURL.absoluteString) }))
            .focusedSceneValue(\.inspectorVisibility, inspector.binding(wide: sizeClass != .compact))
            .inspector(isPresented: inspector.binding(wide: sizeClass != .compact)) {
                PostInspector(post: post, parsed: parsedPost)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
            }
            .task(id: post.blobOid) { await load() }
    }

    /// The workspace is there from the first frame, with loading or an error covering it: it owns the
    /// toolbar's centered pane picker, and that item appearing on its own once the text arrives (just
    /// after switching sections swapped the rest of the toolbar) made NSToolbar throw mid-layout.
    private var content: some View {
        PostWorkspace(styles: library.styles, text: text ?? "", filename: post.path) {
            MarkdownTextView(text: text ?? "", fontSize: fontSize)
        }
        .overlay {
            if text == nil {
                placeholder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
            }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if let loadError {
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

    private var parsedPost: Post? {
        text.flatMap { try? Post(parsing: $0) }
    }

    /// Opens the post as an edit draft (or the one already open) in Drafts.
    private func edit() {
        guard let text else { return }
        drafts.edit(path: post.path, text: text)
        library.section = .drafts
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

extension IndexedPost {
    /// The post on tomarra.com.
    var liveURL: URL { Site.url.appending(path: String(permalink.dropFirst())) }
}

/// Whether the inspector is open: remembered as a column on Mac and iPad, a fresh sheet each time on iPhone.
struct InspectorVisibility: DynamicProperty {
    /// Open by default on Mac, where it's a column. On iPad portrait it slides over the post,
    /// so it starts closed there.
    #if os(macOS)
    @AppStorage("showsInspector") private var wide = true
    #else
    @AppStorage("showsInspector") private var wide = false
    #endif
    @State private var compact = false

    func binding(wide isWide: Bool) -> Binding<Bool> {
        isWide ? $wide : $compact
    }
}

struct InspectorToggle: View {
    @Binding var isPresented: Bool

    var body: some View {
        Toggle(isOn: $isPresented) {
            Label("Inspector", systemImage: "sidebar.trailing")
        }
        .help("Show or hide the inspector (⌥⌘I)")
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
                LabeledContent("Date", value: post.time.map { "\(post.date.formattedShort), \($0.formattedShort)" } ?? post.date.formattedShort)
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
