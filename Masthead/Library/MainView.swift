import SiteKit
import SwiftUI
import SyncEngine

/// Sections → posts → post, collapsing to a stack on iPhone.
struct MainView: View {
    @Environment(Session.self) private var session
    @State var library: Library
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(library: library)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } content: {
            PostListView(library: library)
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
        } detail: {
            if let post = library.selectedPost {
                PostDetailView(library: library, post: post)
                    .id(post.id)
            } else {
                ContentUnavailableView("No Post Selected", systemImage: "doc.text",
                                       description: Text("Pick a post to read it and see its preview."))
            }
        }
        #if os(iOS)
        // Like Mail and Notes on iPad: opening a post makes room by hiding the sidebar.
        .onChange(of: library.selection) { _, selection in
            if selection != nil, columns == .all { columns = .doubleColumn }
        }
        #endif
        .task {
            await library.refresh()
            #if DEBUG
            if let slug = DemoMode.openSlug {
                library.selection = library.index.posts.first { $0.slug == slug }?.id
            }
            #endif
            await library.refreshStyles()
        }
    }
}

struct SidebarView: View {
    @Environment(Session.self) private var session
    @Bindable var library: Library
    @State private var showsAllTags = false

    var body: some View {
        List(selection: sectionBinding) {
            Section("Writing") {
                Label("Drafts", systemImage: "square.and.pencil")
                    .badge(Text("M2"))
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
                Label("Published", systemImage: "globe")
                    .badge(library.index.posts.count)
                    .tag(Library.Section.published)
            }

            Section("Filter") {
                Label("Posts", systemImage: "doc.richtext").badge(library.count(of: .posts))
                    .tag(Library.Section.kind(.posts))
                Label("Links", systemImage: "link").badge(library.count(of: .links))
                    .tag(Library.Section.kind(.links))
                Label("Notes", systemImage: "text.bubble").badge(library.count(of: .notes))
                    .tag(Library.Section.kind(.notes))
            }

            Section("Tags") {
                let tags = library.index.tagCounts
                ForEach(showsAllTags ? tags : Array(tags.prefix(8)), id: \.tag) { item in
                    Label(item.tag, systemImage: "tag").badge(item.count)
                        .tag(Library.Section.tag(item.tag))
                }
                if tags.count > 8 {
                    Button(showsAllTags ? "Show Fewer" : "Show All \(tags.count)") { showsAllTags.toggle() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tint)
                }
            }

            Section("Years") {
                ForEach(library.index.years, id: \.self) { year in
                    Label(String(year), systemImage: "calendar")
                        .tag(Library.Section.year(year))
                }
            }
        }
        .navigationTitle("Masthead")
        .toolbar {
            ToolbarItem {
                Menu("Account", systemImage: "person.crop.circle") {
                    Text("Signed in to \(Site.owner)/\(Site.repo)")
                    Divider()
                    Button("Sign Out", role: .destructive) { session.signOut() }
                }
            }
        }
    }

    private var sectionBinding: Binding<Library.Section?> {
        Binding(get: { library.section }, set: { library.section = $0 ?? .published })
    }
}
