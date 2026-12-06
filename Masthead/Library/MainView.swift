import CaptureKit
#if os(macOS)
import AppKit
#endif
import SiteKit
import SwiftUI
import SyncEngine

/// Sections → posts → post, collapsing to a stack on iPhone.
struct MainView: View {
    let workspace: Workspace

    var body: some View {
        SplitView(library: workspace.library, drafts: workspace.drafts, site: workspace.site, activity: workspace.activity)
            .environment(workspace.linkHealth)
            #if os(macOS)
            // Room for the sidebar, the list and a readable editor; the window can't shrink below it.
            .frame(minWidth: 1000, minHeight: 600)
            #endif
    }
}

private struct SplitView: View {
    @Environment(AppModel.self) private var model
    @Environment(LinkHealth.self) private var linkHealth
    let library: Library
    let drafts: Drafts
    /// The Site section's maintenance PR and screens.
    let site: SiteMaintenance
    let activity: ActivityFeed
    @Environment(\.scenePhase) private var scenePhase
    // Where the window was, for when it reopens: the section, the post and the draft.
    @SceneStorage("section") private var savedSection = ""
    @SceneStorage("post") private var savedPost = ""
    @SceneStorage("draft") private var savedDraft = ""
    @State private var columns = NavigationSplitViewVisibility.all
    /// Manage Site's screen, picked in the content column.
    @State private var sitePage: ManageSitePage?
    /// Focus mode hides the sidebar and list; this is what to bring back after.
    @State private var focus = FocusMode()
    @State private var columnsBeforeFocus: NavigationSplitViewVisibility?

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(library: library, drafts: drafts)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } content: {
            Group {
                if library.section == .maintenance {
                    ManageSiteList(selection: $sitePage)
                } else if library.section == .drafts {
                    DraftListView(drafts: drafts)
                } else if library.section == .dictionary {
                    DictionaryView(dictionary: site.dictionary)
                } else if library.section == .linkHealth {
                    LinkHealthView(health: linkHealth, library: library)
                } else if library.section == .activity {
                    ActivityView(feed: activity)
                } else {
                    PostListView(library: library, drafts: drafts)
                }
            }
            // A fixed minimum: changing it in the same update that swaps the section's toolbar re-lays
            // out NSToolbar mid-pass. Link health asks for more room through its ideal width.
            .navigationSplitViewColumnWidth(min: 280, ideal: library.section == .linkHealth ? 820 : 340)
        } detail: {
            if library.section == .maintenance {
                // Picked in the content column, like a post: one stack, no links pushing a second copy.
                if let sitePage {
                    NavigationStack {
                        if sitePage == .assets {
                            SiteAssetsView(maintenance: site, drafts: drafts)
                        } else {
                            SiteTextMaintenanceView(maintenance: site, page: sitePage)
                        }
                    }
                    .id(sitePage)
                } else {
                    ContentUnavailableView("Nothing Selected", systemImage: "gearshape.2",
                                           description: Text("Pick tags, pages, settings or images to manage."))
                }
            } else if library.section == .dictionary {
                NavigationStack {
                    ChorePullRequestView(maintenance: site, addWord: { await site.dictionary.add($0) })
                }
            } else if library.section == .drafts {
                if drafts.selectedIDs.count > 1 {
                    MultipleDraftsView(drafts: drafts)
                } else if let id = drafts.selectedDraft?.id {
                    DraftEditorView(library: library, drafts: drafts, id: id)
                        .id(id)
                } else {
                    ContentUnavailableView {
                        Label("No Draft Selected", systemImage: "square.and.pencil")
                    } actions: {
                        Button("New Post") { drafts.create(.post) }
                    }
                }
            } else if library.section == .activity {
                ContentUnavailableView("Activity", systemImage: "clock.arrow.circlepath",
                                       description: Text("Pick a pull request or deploy to open it on GitHub."))
            } else if library.section == .linkHealth, library.selectedPost == nil {
                ContentUnavailableView("No Post Selected", systemImage: "link",
                                       description: Text("Pick a post in Link health to read it around the broken link."))
            } else if let post = library.selectedPost {
                PostDetailView(library: library, drafts: drafts, post: post)
                    .id(post.id)
            } else {
                ContentUnavailableView("No Post Selected", systemImage: "doc.text",
                                       description: Text("Pick a post to read it and see its preview."))
            }
        }
        .environment(\.focusMode, focus)
        .onChange(of: focus.isOn) { _, on in
            if on {
                columnsBeforeFocus = columns
                columns = .detailOnly
            } else {
                columns = columnsBeforeFocus ?? .all
                columnsBeforeFocus = nil
            }
        }
        // Focus mode is for the open draft: leaving it ends focus mode.
        .onChange(of: drafts.selection) { _, _ in focus.isOn = false }
        .onChange(of: library.section) { _, _ in focus.isOn = false }
        #if os(iOS)
        // Like Mail and Notes on iPad: opening a post makes room by hiding the sidebar.
        .onChange(of: library.selection) { _, selection in
            if selection != nil, columns == .all { columns = .doubleColumn }
        }
        .onChange(of: drafts.selection) { _, selection in
            if selection != nil, columns == .all { columns = .doubleColumn }
        }
        #endif
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background, .inactive:
                Task { await drafts.syncAllDirty() }
                #if os(iOS)
                model.notifier.scheduleRefresh(inFlight: !drafts.inFlight.isEmpty)
                #endif
            case .active:
                // Pick up what the share extensions, widget and intents left, then sync it.
                drafts.importCaptures()
                Task { await drafts.refresh() }
                // A dictionary change merged elsewhere: the editor's spell checker follows it.
                Task { await library.refreshKnownWords() }
            @unknown default:
                break
            }
        }
        #if os(macOS)
        // The Dock icon counts drafts that need a look: failing checks, a conflict or a failed sync.
        .onChange(of: drafts.attentionCount, initial: true) { _, count in
            NSApp.dockTile.badgeLabel = count == 0 ? nil : String(count)
        }
        #endif
        .onChange(of: model.link, initial: true) { _, link in
            guard let link else { return }
            library.section = .drafts
            drafts.open(link)
            model.link = nil
        }
        .task {
            // An extension saved while the app is running (the Mac, or iPad side by side).
            for await _ in CaptureNotifications.changes() {
                if !drafts.importCaptures().isEmpty { await drafts.syncAllDirty() }
            }
        }
        // Published posts on their way to live: checks, merge and deploy, for the notifications.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: PublishNotifier.foregroundInterval)
                await drafts.refreshPublishing()
                model.notifier.prune(keeping: Set(drafts.drafts.map(\.id)))
            }
        }
        .onChange(of: library.section) { _, section in savedSection = section.storageKey }
        .onChange(of: library.selection) { _, id in savedPost = id ?? "" }
        .onChange(of: drafts.selection) { _, id in savedDraft = id?.uuidString ?? "" }
        .task {
            restoreState()
            drafts.importCaptures()
            async let drafted: Void = drafts.refresh()
            await library.refresh()
            #if DEBUG
            if DemoMode.startsOnLinkHealth { library.section = .linkHealth }
            if let slug = DemoMode.openSlug {
                library.selection = library.index.posts.first { $0.slug == slug }?.id
            }
            if let slug = DemoMode.draftSlug, let post = library.index.posts.first(where: { $0.slug == slug }),
               let text = try? await library.text(of: post) {
                library.section = .drafts
                drafts.setText(text, for: drafts.create(.post))
            }
            #endif
            await library.refreshStyles()
            await library.refreshKnownWords()
            await linkHealth.refresh()
            await drafted
        }
    }

    /// Back to the section, post and draft the window last showed, unless a link already chose.
    private func restoreState() {
        guard library.section == .published, library.selection == nil, drafts.selection == nil else { return }
        if let section = Library.Section(storageKey: savedSection) { library.section = section }
        if !savedPost.isEmpty, library.index.posts.contains(where: { $0.id == savedPost }) { library.selection = savedPost }
        if let id = UUID(uuidString: savedDraft), drafts.draft(id) != nil { drafts.selection = id }
    }
}

struct SidebarView: View {
    @Environment(LinkHealth.self) private var linkHealth
    @Bindable var library: Library
    let drafts: Drafts
    @State private var showsAllTags = false
    #if os(iOS)
    @State private var showsSettings = false
    /// On iPhone, going back to the sidebar clears the list's selection. Hold that as "nothing picked"
    /// rather than falling back to a section, or the collapsed stack pushes that section straight back.
    @State private var isDeselected = false
    #endif
    // Click a section's header (on the Mac, its chevron shows on hover) to fold it away; remembered.
    @AppStorage("sidebar.expandsFilter") private var expandsFilter = true
    @AppStorage("sidebar.expandsTags") private var expandsTags = true
    @AppStorage("sidebar.expandsYears") private var expandsYears = true

    var body: some View {
        List(selection: sectionBinding) {
            Section("Writing") {
                Label("Drafts", systemImage: "square.and.pencil")
                    .badge(drafts.drafts.count)
                    .tag(Library.Section.drafts)
                Label("Published", systemImage: "globe")
                    .badge(library.index.posts.count)
                    .tag(Library.Section.published)
            }

            Section("Site") {
                Label("Manage Site", systemImage: "gearshape.2").tag(Library.Section.maintenance)
                Label("Link health", systemImage: "link.badge.plus")
                    .badge(linkHealth.count)
                    .accessibilityValue(linkHealth.count == 0 ? "No broken links" : "\(linkHealth.count) broken links")
                    .tag(Library.Section.linkHealth)
                Label("Dictionary", systemImage: "character.book.closed")
                    .tag(Library.Section.dictionary)
                Label("Activity", systemImage: "clock.arrow.circlepath")
                    .tag(Library.Section.activity)
            }

            Section("Filter", isExpanded: $expandsFilter) {
                Label("Posts", systemImage: "doc.richtext").badge(library.count(of: .posts))
                    .tag(Library.Section.kind(.posts))
                Label("Links", systemImage: "link").badge(library.count(of: .links))
                    .tag(Library.Section.kind(.links))
                Label("Notes", systemImage: "text.bubble").badge(library.count(of: .notes))
                    .tag(Library.Section.kind(.notes))
            }

            Section("Tags", isExpanded: $expandsTags) {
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

            Section("Years", isExpanded: $expandsYears) {
                ForEach(library.index.years, id: \.self) { year in
                    Label(String(year), systemImage: "calendar")
                        .tag(Library.Section.year(year))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Masthead")
        #if os(iOS)
        .toolbar {
            ToolbarItem {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView()
        }
        // A section picked elsewhere (a link, a draft opened from a post) shows it again.
        .onChange(of: library.section) { _, _ in isDeselected = false }
        #endif
    }

    private var sectionBinding: Binding<Library.Section?> {
        #if os(iOS)
        Binding(get: { isDeselected ? nil : library.section }, set: { section in
            isDeselected = section == nil
            if let section { library.section = section }
        })
        #else
        Binding(get: { library.section }, set: { library.section = $0 ?? .published })
        #endif
    }
}

/// The detail when several drafts are selected (Mac): what can be done to all of them at once.
private struct MultipleDraftsView: View {
    let drafts: Drafts
    @State private var pendingDelete: Set<Draft.ID> = []

    var body: some View {
        let selected = drafts.drafts.filter { drafts.selectedIDs.contains($0.id) }
        ContentUnavailableView {
            Label("\(selected.count) Drafts Selected", systemImage: "square.stack")
        } description: {
            Text(selected.compactMap { $0.displayTitle }.prefix(5).joined(separator: "\n"))
        } actions: {
            Button("Sync All") {
                Task { for draft in selected where !draft.isMerged { await drafts.sync(draft.id) } }
            }
            .disabled(!drafts.canSync)
            Button("Delete…", role: .destructive) { pendingDelete = Set(selected.map(\.id)) }
        }
        .deleteDraftConfirmation(drafts: drafts, pending: $pendingDelete)
    }
}
