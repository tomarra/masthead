import GitHubKit
import SwiftUI
import SyncEngine

/// Open PRs with their checks, recent merges and recent deploys, newest first. Rows open on GitHub.
struct ActivityView: View {
    let feed: ActivityFeed

    var body: some View {
        List {
            if let snapshot = feed.snapshot {
                Section("Open Pull Requests") {
                    if snapshot.open.isEmpty { emptyRow }
                    ForEach(snapshot.open) { item in
                        ActivityRow(title: item.pullRequest.title,
                                    detail: "#\(item.pullRequest.number)\(item.pullRequest.isDraft ? " · Draft" : "")\(item.pullRequest.autoMergeEnabled ? " · Auto-merge on" : "")",
                                    outcome: item.checks, outcomeLabel: Self.checksLabel(item.checks), url: item.pullRequest.htmlURL)
                    }
                }
                Section("Recently Merged") {
                    if snapshot.merged.isEmpty { emptyRow }
                    ForEach(snapshot.merged, id: \.number) { pr in
                        ActivityRow(title: pr.title,
                                    detail: "#\(pr.number)" + (pr.mergedAt.map { " · \($0.formatted(.relative(presentation: .named)))" } ?? ""),
                                    outcome: nil, outcomeLabel: "Merged", url: pr.htmlURL)
                    }
                }
                Section("Deploys") {
                    if snapshot.deploys.isEmpty { emptyRow }
                    ForEach(snapshot.deploys) { run in
                        ActivityRow(title: run.title ?? String(run.headSHA.prefix(7)),
                                    detail: (run.startedAt ?? run.updatedAt).map { $0.formatted(.relative(presentation: .named)) } ?? "",
                                    outcome: run.outcome, outcomeLabel: Self.deployLabel(run.outcome), url: run.htmlURL)
                        if run.outcome == .failure {
                            // A failed deploy leaves the merged post off the site until it runs again.
                            Button(feed.rerunning.contains(run.id) ? "Re-run Requested" : "Re-run Failed Jobs",
                                   systemImage: "arrow.counterclockwise") {
                                Task { await feed.rerun(run); await feed.refresh() }
                            }
                            .disabled(feed.rerunning.contains(run.id))
                        }
                    }
                }
            }
        }
        // Fill the column so loading never changes the split view's layout.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            if feed.snapshot == nil {
                if !feed.isAvailable {
                    ContentUnavailableView("Not Signed In", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text("Sign in to see pull requests and deploys."))
                } else if feed.isLoading {
                    ProgressView("Loading activity…")
                } else if feed.problem != nil {
                    ContentUnavailableView {
                        Label("Couldn't Load Activity", systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button("Try Again") { Task { await feed.refresh() } }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let problem = feed.problem { Banner(text: problem, systemImage: "exclamationmark.triangle", tint: .orange) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let updatedAt = feed.updatedAt {
                Text("Updated \(updatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await feed.refresh() } }
                    .disabled(feed.isLoading || !feed.isAvailable)
                    .help("Reload pull requests and deploys (⌘R)")
            }
        }
        .focusedSceneValue(\.refreshAction, feed.isLoading || !feed.isAvailable ? nil : MenuAction { Task { await feed.refresh() } })
        .refreshable { await feed.refresh() }
        .task {
            while !Task.isCancelled {
                await feed.refresh()
                try? await Task.sleep(for: feed.pollInterval)
            }
        }
    }

    private var emptyRow: some View {
        Text("None").foregroundStyle(.secondary)
    }

    static func checksLabel(_ outcome: RunOutcome?) -> String {
        switch outcome {
        case .success, .neutral: "Checks passed"
        case .failure: "Checks failed"
        case .pending: "Checks running"
        case nil: "No checks yet"
        }
    }

    static func deployLabel(_ outcome: RunOutcome) -> String {
        switch outcome {
        case .success, .neutral: "Live"
        case .failure: "Failed"
        case .pending: "Deploying"
        }
    }

    static func symbol(_ outcome: RunOutcome?) -> String {
        switch outcome {
        case .success, .neutral: "checkmark.circle.fill"
        case .failure: "xmark.octagon.fill"
        case .pending: "clock"
        case nil: "arrow.triangle.pull"
        }
    }

    static func color(_ outcome: RunOutcome?) -> Color {
        switch outcome {
        case .success, .neutral: .green
        case .failure: .red
        case .pending: .orange
        case nil: .secondary
        }
    }
}

/// A pull request or deploy; opens it on GitHub.
private struct ActivityRow: View {
    let title: String
    let detail: String
    let outcome: RunOutcome?
    let outcomeLabel: String
    let url: URL

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: ActivityView.symbol(outcome)).foregroundStyle(ActivityView.color(outcome))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(outcomeLabel).font(.caption).foregroundStyle(ActivityView.color(outcome))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens on GitHub")
        .contextMenu {
            Button("Open on GitHub", systemImage: "arrow.up.forward.square") { openURL(url) }
            Button("Copy Link", systemImage: "doc.on.doc") { Pasteboard.copy(url.absoluteString) }
        }
    }
}
