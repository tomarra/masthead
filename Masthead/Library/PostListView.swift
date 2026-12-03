import SiteKit
import SwiftUI
import SyncEngine

struct PostListView: View {
    @Environment(Session.self) private var session
    @Bindable var library: Library
    let drafts: Drafts

    var body: some View {
        let posts = library.visiblePosts
        List(selection: $library.selection) {
            ForEach(posts) { post in
                PostRow(post: post).tag(post.id)
            }
        }
        .contextMenu(forSelectionType: IndexedPost.ID.self) { ids in
            if let id = ids.first, let post = library.index.posts.first(where: { $0.id == id }) {
                PostContextMenu(post: post, library: library, drafts: drafts)
            }
        }
        .overlay {
            if posts.isEmpty {
                if !library.hasLoaded && library.isRefreshing {
                    ProgressView("Loading posts…")
                } else if !library.search.isEmpty {
                    ContentUnavailableView.search(text: library.search)
                } else if library.hasLoaded {
                    ContentUnavailableView("No Posts", systemImage: "tray", description: Text("Nothing matches this filter."))
                }
            }
        }
        .searchable(text: $library.search, prompt: "Search posts")
        .refreshable { await library.refresh() }
        .navigationTitle(title)
        .safeAreaInset(edge: .top, spacing: 0) { banners }
        .toolbar {
            ToolbarItem {
                NewDraftMenu(drafts: drafts) { library.section = .drafts }
            }
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await library.refresh() }
                }
                .disabled(library.isRefreshing)
                .help("Check GitHub for new and changed posts (⌘R)")
            }
        }
        .focusedSceneValue(\.refreshAction, library.isRefreshing ? nil : { Task { await library.refresh() } })
    }

    private var title: String {
        switch library.section {
        case .drafts: "Drafts"
        case .published: "Published"
        case .kind(.posts): "Posts"
        case .kind(.links): "Links"
        case .kind(.notes): "Notes"
        case .kind(.all): "All"
        case .tag(let tag): "#\(tag)"
        case .year(let year): String(year)
        case .dictionary: "Dictionary"
        case .linkHealth: "Link health"
        }
    }

    @ViewBuilder
    private var banners: some View {
        VStack(spacing: 0) {
            if let warning = session.expiryWarning {
                Banner(text: warning, systemImage: "clock.badge.exclamationmark", tint: .orange)
            }
            if let problem = library.problem {
                Banner(text: problem, systemImage: "exclamationmark.triangle", tint: .red)
            }
        }
    }
}

/// Right-click on a published post.
private struct PostContextMenu: View {
    let post: IndexedPost
    let library: Library
    let drafts: Drafts
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Edit as Draft", systemImage: "square.and.pencil") {
            Task {
                guard let text = try? await library.text(of: post) else { return }
                drafts.edit(path: post.path, text: text)
                library.section = .drafts
            }
        }
        .disabled(!drafts.canSync)
        Button("Open on tomarra.com", systemImage: "safari") { openURL(post.liveURL) }
        Divider()
        Button("Copy Link", systemImage: "link") { Pasteboard.copy(post.liveURL.absoluteString) }
        Button("Copy Markdown Link", systemImage: "text.badge.plus") {
            Pasteboard.copy("[\(post.title ?? post.slug)](\(post.liveURL.absoluteString))")
        }
        ShareLink(item: post.liveURL)
    }
}

private struct PostRow: View {
    let post: IndexedPost

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if post.postLayout == .linkPost {
                    Image(systemName: "link").foregroundStyle(.secondary).imageScale(.small)
                }
                Text(post.title ?? post.slug)
                    .font(.headline)
                    .lineLimit(2)
            }
            if !post.summary.isEmpty {
                Text(post.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                Text(post.date.formattedShort)
                Text("·")
                Text("\(post.readMinutes) min")
                if !post.tags.isEmpty {
                    Text("·")
                    Text(post.tags.joined(separator: " "))
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}

struct Banner: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.callout)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(tint.opacity(0.1))
    }
}

extension PostDate {
    /// `22 Jun 2026`, for compact lists.
    var formattedShort: String {
        let components = DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day)
        return components.date?.formatted(.dateTime.day().month(.abbreviated).year()) ?? description
    }
}

extension PostTime {
    /// `2:32 PM`, in the post's own offset (the site's timezone).
    var formattedShort: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utcOffset.flatMap(TimeZone.init(secondsFromGMT:)) ?? PostDate.siteTimeZone
        let date = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute))
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = calendar.timeZone
        return date?.formatted(style) ?? description
    }
}
