import GitHubKit
import SwiftUI
import SyncEngine

/// Open PRs with their checks, recent merges and recent deploys, newest first. Rows open on GitHub.
struct ActivityView: View {
    let feed: ActivityFeed
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if let problem = feed.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button("Try Again") { Task { await feed.refresh() } }
                }
            }
            if let snapshot = feed.snapshot {
                Section("Open Pull Requests") {
                    if snapshot.open.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(snapshot.open) { item in
                        row(title: item.pullRequest.title,
                            detail: "#\(item.pullRequest.number)\(item.pullRequest.isDraft ? " · Draft" : "")\(item.pullRequest.autoMergeEnabled ? " · Auto-merge on" : "")",
                            outcome: item.checks, outcomeLabel: Self.checksLabel(item.checks), url: item.pullRequest.htmlURL)
                    }
                }
                Section("Recently Merged") {
                    if snapshot.merged.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(snapshot.merged, id: \.number) { pr in
                        row(title: pr.title,
                            detail: "#\(pr.number)" + (pr.mergedAt.map { " · \($0.formatted(.relative(presentation: .named)))" } ?? ""),
                            outcome: nil, outcomeLabel: "Merged", url: pr.htmlURL)
                    }
                }
                Section("Deploys") {
                    if snapshot.deploys.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(snapshot.deploys) { run in
                        VStack(alignment: .leading, spacing: 4) {
                            row(title: run.title ?? String(run.headSHA.prefix(7)),
                                detail: (run.startedAt ?? run.updatedAt).map { $0.formatted(.relative(presentation: .named)) } ?? "",
                                outcome: run.outcome, outcomeLabel: Self.deployLabel(run.outcome), url: run.htmlURL)
                            if run.outcome == .failure {
                                // A failed deploy leaves the merged post off the site until it runs again.
                                Button(feed.rerunning.contains(run.id) ? "Re-run Requested" : "Re-run Failed Jobs") {
                                    Task { await feed.rerun(run); await feed.refresh() }
                                }
                                .disabled(feed.rerunning.contains(run.id))
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            } else if feed.isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else if !feed.isAvailable {
                ContentUnavailableView("Not Signed In", systemImage: "person.crop.circle.badge.questionmark")
            }
        }
        .navigationTitle("Activity")
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await feed.refresh() } }
                    .disabled(feed.isLoading || !feed.isAvailable)
            }
        }
        .refreshable { await feed.refresh() }
        .safeAreaInset(edge: .bottom) {
            if let updatedAt = feed.updatedAt {
                Text("Updated \(updatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary).padding(6)
            }
        }
        .task {
            while !Task.isCancelled {
                await feed.refresh()
                try? await Task.sleep(for: feed.pollInterval)
            }
        }
    }

    private func row(title: String, detail: String, outcome: RunOutcome?, outcomeLabel: String, url: URL) -> some View {
        Button { openURL(url) } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: Self.symbol(outcome)).foregroundStyle(Self.color(outcome))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(outcomeLabel).font(.caption).foregroundStyle(Self.color(outcome))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens on GitHub")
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
