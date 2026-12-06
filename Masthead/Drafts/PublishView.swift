import EditorKit
import GitHubKit
import SiteKit
import SwiftUI
import SyncEngine

/// Publish: the PR on the left, its checks, merge and deploy on the right, and the fixes for a failing
/// spelling check. Polls every 15 seconds while open, until the post is live.
struct PublishView: View {
    @Environment(AppModel.self) private var model
    let library: Library
    let drafts: Drafts
    let id: Draft.ID
    /// True in the Mac's Publish window, which closes like any window rather than with a button.
    var isWindow = false
    /// Closes the sheet (or shows the editor) and selects the word there.
    let fixInEditor: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var keepDate = false
    @State private var mergeWhenGreen = true

    var body: some View {
        NavigationStack {
            Group {
                if let draft = drafts.draft(id) {
                    content(draft)
                } else {
                    ContentUnavailableView("Draft Deleted", systemImage: "trash")
                }
            }
            .navigationTitle(isWindow ? "Publish · \(drafts.draft(id)?.displayTitle ?? "Untitled")" : "Publish")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if !isWindow {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back to Editor") { dismiss() }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 860, minHeight: 600)
        #endif
        .task(id: id) { await poll() }
    }

    private func poll() async {
        if let draft = drafts.draft(id) {
            mergeWhenGreen = draft.publishing?.mergeWhenGreen ?? true
        }
        while !Task.isCancelled {
            await drafts.refreshStatus(id)
            let stage = drafts.statuses[id]?.stage
            if stage == .merged || stage == .deploying || stage == .live {
                await library.refresh()
            }
            if stage == .live || stage == .closed { return }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    private func content(_ draft: Draft) -> some View {
        let status = drafts.statuses[id]
        let layout = sizeClass == .compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        return ScrollView {
            VStack(spacing: 16) {
                if let problem = drafts.publishProblems[id] ?? draft.syncError {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.red.opacity(0.08), in: .rect(cornerRadius: 10))
                }
                if needsPublish(draft), !draft.imagesMissingAlt.isEmpty {
                    missingAltNotice(draft.imagesMissingAlt)
                }
                layout {
                    VStack(alignment: .leading, spacing: 16) {
                        summaryCard(draft, status: status)
                        actionsCard(draft, status: status)
                        if let url = draft.remote?.pullRequest?.url {
                            Button("Open on GitHub", systemImage: "arrow.up.forward.square") { openURL(url) }
                                .buttonStyle(.borderless)
                        }
                    }
                    .frame(maxWidth: sizeClass == .compact ? .infinity : 340)
                    stepsCard(draft, status: status)
                }
            }
            .padding(20)
        }
        .background(.background.secondary)
    }

    /// Alt text is required before Publish: what's missing, and the way back to the editor.
    private func missingAltNotice(_ images: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(images.count == 1 ? "1 image needs alt text before publishing" : "\(images.count) images need alt text before publishing",
                  systemImage: "text.below.photo")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(images.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Describe each image for people using a screen reader: in Write mode, on its card; in Markdown, between the square brackets.")
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.orange.opacity(0.08), in: .rect(cornerRadius: 10))
    }

    // MARK: Left column

    private func summaryCard(_ draft: Draft, status: PublishStatus?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let pr = draft.remote?.pullRequest {
                Text("PULL REQUEST #\(pr.number)").font(.caption).foregroundStyle(.secondary)
                Text(status?.pullRequest.title ?? pr.title).font(.title2.bold())
            }
            if let branch = draft.remote?.branch {
                Text("\(branch) → \(Site.defaultBranch)").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            StageBadge(stage: status?.stage, isPublishing: drafts.publishing.contains(id))
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Files").foregroundStyle(.secondary)
                    Text(filesSummary(draft))
                }
                GridRow {
                    Text(draft.isEdit ? "Date" : "Publish date").foregroundStyle(.secondary)
                    Text(dateSummary(draft))
                }
                GridRow {
                    Text("Permalink").foregroundStyle(.secondary)
                    Text(publishPath(draft).permalink).textSelection(.enabled)
                }
            }
            .font(.callout)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private func actionsCard(_ draft: Draft, status: PublishStatus?) -> some View {
        let isPublished = !needsPublish(draft)
        let busy = drafts.publishing.contains(id)
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { mergeWhenGreen }, set: { value in
                mergeWhenGreen = value
                if isPublished { Task { await drafts.setMergeWhenGreen(value, for: id) } }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Merge when green")
                    Text("Uses GitHub auto-merge once required checks pass").font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(busy || status?.isMerged == true)

            if !isPublished, !draft.isEdit {
                Toggle(isOn: $keepDate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep original date")
                        Text("For a backdated post; otherwise it's dated today").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(busy)
            }

            if !isPublished {
                Button {
                    // Notifications ("Checks passed", "Live on tomarra.com") only matter from here on.
                    model.notifier.requestAuthorization()
                    Task { await drafts.publish(id, keepDate: keepDate, mergeWhenGreen: mergeWhenGreen) }
                } label: {
                    Label(busy ? "Publishing…" : "Publish", systemImage: "paperplane.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy || draft.remote?.pullRequest == nil || draft.conflict != nil || draft.syncBlocker != nil
                          || !draft.imagesMissingAlt.isEmpty)
            } else if status?.stage == .readyToMerge, status?.pullRequest.autoMergeEnabled == false {
                Button {
                    Task { await drafts.merge(id) }
                } label: {
                    Label("Squash and Merge", systemImage: "arrow.triangle.merge").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy)
            }
        }
        .toggleStyle(.switch)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 16))
    }

    // MARK: Right column

    private func stepsCard(_ draft: Draft, status: PublishStatus?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Checks and deploy").font(.title3.bold()).padding(.bottom, 12)
            if let status {
                StepRow(state: status.isReadyForReview ? .done : .waiting, title: "Ready for review",
                        detail: status.isReadyForReview ? "Draft PR marked ready" : "Still a draft PR; Publish marks it ready")
                ForEach(status.checks) { check in
                    StepRow(state: StepRow.State(check.outcome), title: check.name, detail: detail(for: check, in: status))
                }
                StepRow(state: status.isMerged ? .done : .waiting, title: "Squash merge to \(Site.defaultBranch)",
                        detail: mergeDetail(status))
                StepRow(state: deployState(status), title: "Deploy Jekyll site to Pages", detail: deployDetail(status))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }

            if let status, !status.spelling.isEmpty, !status.isMerged {
                ForEach(status.spelling) { spelling in
                    SpellingCard(spelling: spelling, busy: drafts.publishing.contains(id),
                                 add: { Task { await drafts.addToDictionary(spelling.issue.word, for: id) } },
                                 change: { replacement in replace(spelling.issue.word, with: replacement, in: draft) },
                                 fix: { fixInEditor(spelling.issue.word) })
                        .padding(.top, 16)
                }
            }
            if let status, !status.problems.isEmpty {
                CheckProblemsCard(problems: status.problems, postPath: draft.remote?.path ?? draft.path.repoPath)
                    .padding(.top, 16)
            }
            if status?.stage == .live {
                LiveBanner(url: liveURL(draft)) {
                    drafts.dismissPublished(id)
                    dismiss()
                }
                .padding(.top, 16)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 16))
    }

    // MARK: Text

    /// Publish hasn't been done, or GitHub still has the PR as a draft well after it was (an earlier
    /// Publish that failed partway): either way, Publish is offered.
    private func needsPublish(_ draft: Draft) -> Bool {
        guard draft.publishing != nil else { return true }
        guard let status = drafts.statuses[id] else { return false }
        return status.pullRequest.state == .open && !status.isReadyForReview
    }

    private func filesSummary(_ draft: Draft) -> String {
        let images = Set(draft.imagesToCommit + draft.syncedImages).count
        let post = draft.isEdit ? "1 post edited" : "1 post"
        return images == 0 ? post : "\(post), \(images) image\(images == 1 ? "" : "s")"
    }

    private func dateSummary(_ draft: Draft) -> String {
        if draft.isEdit || keepDate || !needsPublish(draft) {
            return draft.post?.time.map { "\(draft.date) \($0.formattedShort)" } ?? draft.date.description
        }
        let today = PostDate.today()
        return draft.date == today ? "Today, at the time you publish" : "Today, at the time you publish (file renamed from \(draft.date))"
    }

    /// The path once published: dated today unless kept.
    private func publishPath(_ draft: Draft) -> PostPath {
        guard !draft.isEdit, !keepDate, needsPublish(draft) else { return draft.path }
        return PostPath(date: PostDate.today(), slug: draft.slug)
    }

    private func liveURL(_ draft: Draft) -> URL {
        Site.url.appending(path: String(draft.path.permalink.dropFirst()))
    }

    private func detail(for check: PublishStatus.Check, in status: PublishStatus) -> String {
        let time = check.duration.map { " · \(Int($0.rounded())) s" } ?? ""
        switch (check.name, check.outcome) {
        case (_, .pending): return "Running…"
        case ("Validate Spelling", .failure):
            let n = status.spelling.count
            return n == 0 ? "Failed" : "\(n) unknown word\(n == 1 ? "" : "s")"
        case ("Validate Spelling", .success): return "No unknown words"
        case ("Validate Build", .success): return "bundle exec jekyll build\(time)"
        case ("Validate PR Title", .success): return "Matches the semantic PR rules"
        case (_, .failure): return "Failed\(time)"
        default: return "Passed\(time)"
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
        guard let run = status.deploy else { return status.isMerged ? "Waiting for the run to start…" : "Starts after merge" }
        switch run.outcome {
        case .success:
            let time = zip(run.startedAt, run.updatedAt).map { " · \(Duration.seconds($1.timeIntervalSince($0)).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated)))" } ?? ""
            return status.isLive ? "Deployed\(time)" : "Deployed\(time); waiting for the page to answer"
        case .failure: return "The deploy failed"
        default: return "Deploying…"
        }
    }

    /// Changes every whole-word use of `word` in the body's prose to `replacement` (never front matter,
    /// link destinations, code or URLs); the next sync commits it.
    private func replace(_ word: String, with replacement: String, in draft: Draft) {
        let text = draft.text as NSString
        var result = draft.text
        for range in MarkdownStyler.proseWordRanges(of: word, in: text).reversed() {
            result = (result as NSString).replacingCharacters(in: range, with: replacement)
        }
        drafts.setText(result, for: id)
        Task { await drafts.sync(id) }
    }
}

private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

/// "Checks failing", "Live" and the rest, as a colored capsule.
struct StageBadge: View {
    let stage: PublishStatus.Stage?
    var isPublishing = false

    var body: some View {
        let (text, color) = label
        Text(text)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: .capsule)
    }

    private var label: (String, Color) {
        if isPublishing { return ("Working…", .secondary) }
        switch stage {
        case nil: return ("Checking…", .secondary)
        case .drafting: return ("Draft", .secondary)
        case .checksRunning: return ("Checks running", .blue)
        case .checksFailing: return ("Checks failing", .red)
        case .readyToMerge: return ("Ready to merge", .green)
        case .merged, .deploying: return ("Deploying", .blue)
        case .deployFailed: return ("Deploy failed", .red)
        case .live: return ("Live", .green)
        case .closed: return ("Closed", .secondary)
        }
    }
}

struct StepRow: View {
    enum State {
        case done, failed, running, waiting

        init(_ outcome: RunOutcome) {
            switch outcome {
            case .success, .neutral: self = .done
            case .failure: self = .failed
            case .pending: self = .running
            }
        }
    }

    let state: State
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            icon.frame(width: 28, height: 28)
                .accessibilityLabel(stateName)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        // "Validate Build, passed, bundle exec jekyll build · 41 s" as one VoiceOver stop.
        .accessibilityElement(children: .combine)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// The icon's meaning, since its color and shape carry it on screen.
    private var stateName: String {
        switch state {
        case .done: "Passed"
        case .failed: "Failed"
        case .running: "Running"
        case .waiting: "Waiting"
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).font(.title3)
        case .running: ProgressView().controlSize(.small)
        case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary).font(.title3)
        }
    }
}

/// One flagged word: add it to the dictionary, take cspell's suggestion, or go fix it by hand.
struct SpellingCard: View {
    let spelling: PublishStatus.Spelling
    let busy: Bool
    let add: () -> Void
    let change: (String) -> Void
    let fix: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let lines = spelling.lines.map(String.init).joined(separator: ", ")
            let flagged = Text("cspell flagged “\(spelling.issue.word)”").font(.headline)
            let location = Text(" · line\(spelling.lines.count == 1 ? "" : "s") \(lines)").foregroundStyle(.secondary)
            Text("\(flagged)\(location)")
            HStack {
                Button("Add “\(spelling.issue.word.lowercased())” to Dictionary", action: add)
                    .buttonStyle(.borderedProminent)
                ForEach(spelling.issue.suggestions.prefix(2), id: \.self) { suggestion in
                    Button("Change to “\(suggestion)”") { change(suggestion) }
                }
                Button("Fix in Editor", action: fix)
            }
            .disabled(busy)
            Text("Adding writes the word in lowercase to .vscode/cspell.json on this branch. Checks run again.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.08), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.3)))
    }
}

struct LiveBanner: View {
    let url: URL
    let done: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Live on tomarra.com").font(.title3.bold()).foregroundStyle(.green)
                Text("\(url.host() ?? "")\(url.path()) returned 200").font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button("Open") { openURL(url) }.buttonStyle(.borderedProminent).tint(.green)
            ShareLink(item: url)
            Button("Done", action: done)
        }
        .padding(16)
        .background(.green.opacity(0.1), in: .rect(cornerRadius: 12))
    }
}

/// The errors failing checks reported, grouped by check, each with its file and line when known.
struct CheckProblemsCard: View {
    let problems: [PublishStatus.Problem]
    /// The draft's own file, shown as just "Line 12".
    var postPath: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(checks, id: \.self) { check in
                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.title(for: check)).font(.headline)
                    ForEach(problems.filter { $0.check == check }) { problem in
                        VStack(alignment: .leading, spacing: 2) {
                            if let location = location(of: problem) {
                                Text(location).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Text(problem.message).font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.1), in: .rect(cornerRadius: 12))
    }

    private var checks: [String] {
        problems.map(\.check).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func title(for check: String) -> String {
        check == "Validate Build" ? "The site didn't build" : "\(check) failed"
    }

    private func location(of problem: PublishStatus.Problem) -> String? {
        guard let path = problem.path else { return nil }
        if path == postPath { return problem.line.map { "Line \($0)" } }
        return problem.line.map { "\(path):\($0)" } ?? path
    }
}
