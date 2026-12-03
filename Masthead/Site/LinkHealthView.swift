import GitHubKit
import SiteKit
import SwiftUI
import SyncEngine

/// Link health: the broken links from the weekly Site Link Check, a fix for each, and the one
/// `fix:` PR that carries them. A table on Mac and iPad; stacked rows on iPhone.
struct LinkHealthView: View {
    @Bindable var health: LinkHealth
    let library: Library

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @State private var replacing: BrokenLink?
    @State private var sortOrder = [KeyPathComparator(\BrokenLink.path)]
    @State private var selectedLink: BrokenLink.ID?

    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let problem = health.problem {
                    LinkBanner(text: problem, systemImage: "exclamationmark.triangle.fill", color: .red)
                }
                if let started = health.checkerStartedAt {
                    LinkBanner(text: "Link checker started \(started.formatted(date: .omitted, time: .shortened)). A new report appears here when the run finds something.",
                           systemImage: "clock", color: .blue)
                }
                if health.links.isEmpty {
                    emptyState
                } else if isCompact {
                    compactList
                } else {
                    table
                }
                if health.branch?.pullRequest != nil {
                    FixPullRequestCard(health: health)
                }
                if !health.links.isEmpty {
                    explanations
                    Text("All fixes ride on one branch, \(health.branchName). Merging the PR closes the report issue.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .padding(isCompact ? 16 : 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Link health")
        #if os(iOS)
        .navigationBarTitleDisplayMode(isCompact ? .inline : .automatic)
        #endif
        .refreshable { await health.refresh() }
        .focusedSceneValue(\.refreshAction, MenuAction { Task { await health.refresh() } })
        .task { await poll() }
        .sheet(item: $replacing) { link in
            ReplaceLinkView(health: health, link: link, post: library.index.post(for: link))
        }
    }

    /// Re-reads the reports on appear, then the fix PR's checks every 15 seconds while it's open.
    private func poll() async {
        await health.refresh()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(15))
            guard health.branch?.pullRequest != nil, health.status?.stage != .live, health.status?.stage != .closed else { continue }
            await health.refreshStatus()
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        let layout = isCompact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                if !isCompact {
                    Text("Link health").font(.largeTitle.bold())
                }
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            if !isCompact { Spacer(minLength: 16) }
            HStack(spacing: 10) {
                Button("Run checker now") { Task { await health.runChecker() } }
                    .disabled(health.isWorking || health.checkerStartedAt != nil)
                    .help("Starts the Site Link Check workflow on main")
                fixPullRequestButton
            }
            .controlSize(.large)
        }
    }

    private var subtitle: String {
        var parts = ["From the weekly Site Link Check run"]
        let numbers = health.report.issues.map { "#\($0.number)" }.joined(separator: ", ")
        parts.append(numbers.isEmpty ? "no open “Link Checker Report”" : "issue “Link Checker Report” \(numbers)")
        if let lastRun = health.report.lastRun { parts.append("last run \(Self.runDate(lastRun))") }
        return parts.joined(separator: " · ")
    }

    /// "Sunday 6:00 PM" within a week, else "Nov 29, 6:00 PM".
    static func runDate(_ date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 6 * 86_400 {
            return date.formatted(.dateTime.weekday(.wide).hour().minute())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    @ViewBuilder
    private var fixPullRequestButton: some View {
        let count = health.staged.count
        let changes = "\(count) change\(count == 1 ? "" : "s")"
        if count > 0 || health.branch?.pullRequest == nil {
            Button {
                Task { await health.openFixPullRequest() }
            } label: {
                if health.isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Text(health.branch?.pullRequest == nil ? "Open fix PR (\(changes))" : "Add to fix PR (\(changes))")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(count == 0 || health.isWorking || health.status?.isMerged == true)
        } else if let pr = health.branch?.pullRequest {
            Button("View fix PR #\(pr.number)") { openURL(pr.url) }
        }
    }

    // MARK: Table (Mac and iPad)

    /// A real table: sortable columns, a selection, arrow keys, and a context menu per row. It sits
    /// in the page's scroll view, so it's as tall as its rows and doesn't scroll itself.
    private var table: some View {
        let links = health.links.sorted(using: sortOrder)
        return Table(links, selection: $selectedLink, sortOrder: $sortOrder) {
            TableColumn("Post", value: \.path) { link in
                postCell(link)
            }
            .width(min: 140, ideal: 190, max: 300)
            TableColumn("Broken Link", value: \.url) { link in
                Text(link.url)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(link.detail)
            }
            TableColumn("Status", value: \.statusText) { link in
                StatusBadge(status: link.status)
            }
            .width(min: 64, ideal: 76, max: 120)
            TableColumn("Action") { link in
                ActionCell(health: health, link: link, replace: { replacing = link }, compact: true)
            }
            .width(min: 90, ideal: 150)
        }
        #if os(macOS)
        .contextMenu(forSelectionType: BrokenLink.ID.self) { ids in
            if let link = links.first(where: { ids.contains($0.id) }) { rowMenu(link) }
        } primaryAction: { ids in
            // Double-click reads the post around the link.
            if let link = links.first(where: { ids.contains($0.id) }), let post = library.index.post(for: link) {
                library.selection = post.id
            }
        }
        #else
        .contextMenu(forSelectionType: BrokenLink.ID.self) { ids in
            if let link = links.first(where: { ids.contains($0.id) }) { rowMenu(link) }
        }
        #endif
        .scrollDisabled(true)
        .frame(height: CGFloat(links.count) * Self.rowHeight + Self.headerHeight)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }

    // A two-line row and the header, as the Mac's table draws them.
    private static let rowHeight: CGFloat = 41
    private static let headerHeight: CGFloat = 30

    @ViewBuilder
    private func rowMenu(_ link: BrokenLink) -> some View {
        if health.resolution(of: link) == nil {
            Button("Replace…") { replacing = link }
            Button("Unlink") { health.stage(LinkFix(link: link, action: .unlink)) }
                .disabled(health.canUnlink(link) != true)
            Button("Ignore") { health.stage(LinkFix(link: link, action: .ignore)) }
            Divider()
        }
        if let url = URL(string: link.url) {
            Button("Open Link", systemImage: "safari") { openURL(url) }
        }
        Button("Copy Link", systemImage: "doc.on.doc") { Pasteboard.copy(link.url) }
        if let post = library.index.post(for: link) {
            Button("Show Post", systemImage: "doc.text") { library.selection = post.id }
        }
    }

    @ViewBuilder
    private func postCell(_ link: BrokenLink) -> some View {
        if let post = library.index.post(for: link) {
            Button {
                library.selection = post.id
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.title ?? post.slug).fontWeight(.semibold).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    Text(post.date.formattedShort).font(.callout).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .help("Show this post")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(link.path).fontWeight(.semibold)
                Text("Site file").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Rows (iPhone)

    private var compactList: some View {
        VStack(spacing: 12) {
            ForEach(health.links) { link in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top) {
                        postCell(link)
                        Spacer()
                        StatusBadge(status: link.status)
                    }
                    Text(link.url)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    ActionCell(health: health, link: link, replace: { replacing = link })
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: .rect(cornerRadius: 12))
            }
        }
    }

    // MARK: Explanations

    private var explanations: some View {
        let cards = [
            ("Replace…", "Opens the post at the link, with an Internet Archive suggestion, and edits it in place."),
            ("Unlink", "Keeps the words and removes the link."),
            ("Ignore", "Adds the URL to .lycheeignore in the same PR."),
        ]
        let layout = isCompact ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout {
            ForEach(cards, id: \.0) { title, text in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).fontWeight(.semibold)
                    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(.background.secondary, in: .rect(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if health.isLoading && !health.hasLoaded {
            ProgressView().frame(maxWidth: .infinity).padding(40)
        } else {
            ContentUnavailableView("No Broken Links", systemImage: "checkmark.seal",
                                   description: Text("There's no open Link Checker Report. The checker runs every Sunday, or now from the button above."))
        }
    }
}

/// 404, Timeout, Error as a tinted capsule.
struct StatusBadge: View {
    let status: LinkStatus

    var body: some View {
        Text(status.description)
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .rect(cornerRadius: 6))
            .fixedSize()
    }

    private var color: Color {
        switch status {
        case .http(let code) where code >= 500: .red
        case .http: .red
        case .timeout: .orange
        case .error, .other: .purple
        }
    }
}

/// Replace…, Unlink and Ignore; or what was chosen, with Undo while it's only on this device.
struct ActionCell: View {
    let health: LinkHealth
    let link: BrokenLink
    let replace: () -> Void
    /// The table's narrow column: one Fix menu instead of three buttons.
    var compact = false

    var body: some View {
        switch health.resolution(of: link) {
        case .staged(let fix):
            HStack(spacing: 6) {
                ResolvedBadge(text: "\(fix.pastTense) · in PR")
                Button("Undo", systemImage: "arrow.uturn.backward") { health.unstage(link) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Take this fix out before the PR is opened")
            }
        case .committed(let fix):
            ResolvedBadge(text: "\(fix?.pastTense ?? "Fixed") · in PR")
        case nil where compact:
            Menu("Fix") {
                Button("Replace…", action: replace)
                Button("Unlink") { health.stage(LinkFix(link: link, action: .unlink)) }
                    .disabled(health.canUnlink(link) != true)
                Button("Ignore") { health.stage(LinkFix(link: link, action: .ignore)) }
            }
            .fixedSize()
            .help("Replace, unlink or ignore this link")
            .disabled(health.isWorking || health.status?.isMerged == true)
        case nil:
            HStack(spacing: 8) {
                Button("Replace…", action: replace)
                Button("Unlink") { health.stage(LinkFix(link: link, action: .unlink)) }
                    .disabled(health.canUnlink(link) != true)
                    .help(health.canUnlink(link) == false ? "This link is a front-matter value or an image source; replace or ignore it" : "Keep the words, remove the link")
                Button("Ignore") { health.stage(LinkFix(link: link, action: .ignore)) }
                    .help("Add it to .lycheeignore")
            }
            .fixedSize()
            .disabled(health.isWorking || health.status?.isMerged == true)
        }
    }
}

struct ResolvedBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(.green)
            .background(.green.opacity(0.14), in: .rect(cornerRadius: 6))
            .fixedSize()
    }
}

private struct LinkBanner: View {
    let text: String
    let systemImage: String
    let color: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.08), in: .rect(cornerRadius: 10))
    }
}

/// The fix PR's checks, merge and deploy, with the same rows as Publish.
struct FixPullRequestCard: View {
    let health: LinkHealth
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    if let pr = health.branch?.pullRequest {
                        Text("PULL REQUEST #\(pr.number)").font(.caption).foregroundStyle(.secondary)
                        Text(health.status?.pullRequest.title ?? pr.title).font(.title3.bold())
                    }
                    if let branch = health.branch?.branch {
                        Text("\(branch) → \(Site.defaultBranch)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Spacer()
                StageBadge(stage: health.status?.stage, isPublishing: health.isWorking)
            }
            .padding(.bottom, 8)

            if let status = health.status {
                ForEach(status.checks) { check in
                    StepRow(state: StepRow.State(check.outcome), title: check.name,
                            detail: check.outcome == .pending ? "Running…" : check.outcome == .failure ? "Failed" : "Passed")
                }
                StepRow(state: status.isMerged ? .done : .waiting, title: "Squash merge to \(Site.defaultBranch)",
                        detail: status.isMerged ? "Merged; the report issue is closed" : "Closes the report issue")
                StepRow(state: deployState(status), title: "Deploy Jekyll site to Pages", detail: deployDetail(status))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }

            HStack {
                if health.status?.stage == .readyToMerge || health.status?.stage == .checksRunning {
                    Button("Squash and Merge", systemImage: "arrow.triangle.merge") { Task { await health.merge() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(health.isWorking || health.status?.stage != .readyToMerge)
                }
                if health.status?.stage == .live {
                    Text("The fixes are live.").foregroundStyle(.green).fontWeight(.semibold)
                    Spacer()
                    Button("Done") { Task { await health.finish() } }
                } else {
                    Spacer()
                }
                if let url = health.branch?.pullRequest?.url {
                    Button("Open on GitHub", systemImage: "arrow.up.forward.square") { openURL(url) }
                        .buttonStyle(.borderless)
                }
            }
            .padding(.top, 14)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }

    private func deployState(_ status: PublishStatus) -> StepRow.State {
        switch status.stage {
        case .live: .done
        case .deployFailed: .failed
        case .deploying, .merged: .running
        default: .waiting
        }
    }

    private func deployDetail(_ status: PublishStatus) -> String {
        switch status.stage {
        case .live: "Deployed"
        case .deployFailed: "The deploy failed"
        case .deploying, .merged: "Deploying…"
        default: "Starts after merge"
        }
    }
}

extension BrokenLink {
    /// "404", "Timeout" and so on, for sorting the Status column.
    var statusText: String { status.description }
}
