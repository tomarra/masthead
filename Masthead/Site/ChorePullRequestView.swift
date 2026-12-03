import GitHubKit
import SiteKit
import SwiftUI
import SyncEngine

/// The open maintenance PR: its checks, merge and deploy, with the Publish screen's badge and steps.
/// Shared by the Site section's screens; polls every 15 seconds while on screen.
struct ChorePullRequestView: View {
    let maintenance: SiteMaintenance
    /// Adds a word cspell flagged, for the spelling check's fixes. Nil hides the button.
    var addWord: ((String) async -> Bool)?

    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let pr = maintenance.pullRequest {
                content(pr, status: maintenance.status)
            } else {
                ContentUnavailableView {
                    Label("No Pending Site Changes", systemImage: "checkmark.seal")
                } description: {
                    Text("Site edits collect on one \(SiteChores.branchPrefix) pull request until you merge it.")
                }
            }
        }
        .navigationTitle("Pull Request")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            while !Task.isCancelled {
                await maintenance.refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func content(_ pr: PullRequest, status: PublishStatus?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let problem = maintenance.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.red.opacity(0.08), in: .rect(cornerRadius: 10))
                }
                summaryCard(pr, status: status)
                stepsCard(status)
            }
            .padding(20)
        }
        .background(.background.secondary)
    }

    private func summaryCard(_ pr: PullRequest, status: PublishStatus?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PULL REQUEST #\(pr.number)").font(.caption).foregroundStyle(.secondary)
            Text(status?.pullRequest.title ?? pr.title).font(.title2.bold())
            Text("\(pr.headRef) → \(Site.defaultBranch)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            StageBadge(stage: status?.stage, isPublishing: maintenance.isWorking)

            if pr.state == .open {
                Divider()
                Toggle(isOn: Binding(get: { status?.pullRequest.autoMergeEnabled ?? false },
                                     set: { on in Task { await maintenance.setMergeWhenGreen(on) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Merge when green")
                        Text("Uses GitHub auto-merge once required checks pass").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .disabled(maintenance.isWorking || status == nil)

                if status?.stage == .readyToMerge, status?.pullRequest.autoMergeEnabled == false {
                    Button {
                        Task { await maintenance.merge() }
                    } label: {
                        Label("Squash and Merge", systemImage: "arrow.triangle.merge").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(maintenance.isWorking)
                }
            }
            Button("Open on GitHub", systemImage: "arrow.up.forward.square") { openURL(pr.htmlURL) }
                .buttonStyle(.borderless)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 16))
    }

    private func stepsCard(_ status: PublishStatus?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Checks and deploy").font(.title3.bold()).padding(.bottom, 12)
            if let status {
                ForEach(status.checks) { check in
                    StepRow(state: StepRow.State(check.outcome), title: check.name, detail: detail(check, status: status))
                }
                StepRow(state: status.isMerged ? .done : .waiting, title: "Squash merge to \(Site.defaultBranch)",
                        detail: mergeDetail(status))
                StepRow(state: deployState(status), title: "Deploy Jekyll site to Pages", detail: deployDetail(status))

                if let addWord, !status.spelling.isEmpty, !status.isMerged {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("cspell flagged these words").font(.headline)
                        ForEach(status.spelling) { spelling in
                            HStack {
                                Text(spelling.issue.word)
                                Spacer()
                                Button("Add “\(spelling.issue.word.lowercased())”") {
                                    Task { _ = await addWord(spelling.issue.word) }
                                }
                                .disabled(maintenance.isWorking)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.08), in: .rect(cornerRadius: 12))
                    .padding(.top, 16)
                }
                if !status.buildErrors.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("The site didn't build").font(.headline)
                        ForEach(status.buildErrors, id: \.self) { Text($0).font(.callout.monospaced()).textSelection(.enabled) }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: .rect(cornerRadius: 12))
                    .padding(.top, 16)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 16))
    }

    private func detail(_ check: PublishStatus.Check, status: PublishStatus) -> String {
        switch (check.name, check.outcome) {
        case (_, .pending): "Running…"
        case ("Validate Spelling", .failure):
            status.spelling.isEmpty ? "Failed" : "\(status.spelling.count) unknown word\(status.spelling.count == 1 ? "" : "s")"
        case (_, .failure): "Failed"
        default: "Passed"
        }
    }

    private func mergeDetail(_ status: PublishStatus) -> String {
        if status.isMerged { return "Merged as \(status.pullRequest.title) (#\(status.pullRequest.number))" }
        if status.pullRequest.autoMergeEnabled { return "Merges automatically when the checks pass" }
        if status.stage == .closed { return "The pull request was closed" }
        return "Waits for green checks"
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
        case .deploying: "Deploying…"
        case .merged: "Waiting for the run to start…"
        default: "Starts after merge"
        }
    }
}
