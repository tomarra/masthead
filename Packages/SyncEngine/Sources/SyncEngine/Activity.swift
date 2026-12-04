import Foundation
import GitHubKit

/// What Activity reads: open and recent pull requests, their checks, and the deploys.
public protocol ActivitySource: Sendable {
    func openPullRequests(base: String) async throws -> [PullRequest]
    func recentlyClosedPullRequests(base: String, count: Int) async throws -> [PullRequest]
    func checkRuns(ref: String) async throws -> [CheckRun]
    func recentWorkflowRuns(workflowFile: String, count: Int) async throws -> [WorkflowRun]
    func rerunFailedJobs(runID: Int) async throws
}

extension GitHubClient: ActivitySource {}

/// Open PRs with their checks, recent merges and recent deploys, read together.
public struct ActivitySnapshot: Sendable, Equatable {
    public struct OpenPullRequest: Sendable, Equatable, Identifiable {
        public let pullRequest: PullRequest
        /// Every check on the head folded into one; nil when none have reported.
        public let checks: RunOutcome?
        public var id: Int { pullRequest.number }
    }

    public var open: [OpenPullRequest]
    public var merged: [PullRequest]
    public var deploys: [WorkflowRun]

    public init(open: [OpenPullRequest] = [], merged: [PullRequest] = [], deploys: [WorkflowRun] = []) {
        self.open = open
        self.merged = merged
        self.deploys = deploys
    }

    public static func load(from source: any ActivitySource, base: String = "main", recent: Int = 10) async throws -> Self {
        async let openPRs = source.openPullRequests(base: base)
        async let closed = source.recentlyClosedPullRequests(base: base, count: recent * 2)
        async let runs = source.recentWorkflowRuns(workflowFile: Publisher.deployWorkflow, count: recent)
        var open: [OpenPullRequest] = []
        for pr in try await openPRs {
            let checks = try await source.checkRuns(ref: pr.headSHA)
            open.append(OpenPullRequest(pullRequest: pr, checks: fold(checks.map(\.outcome))))
        }
        let merged = try await closed.filter { $0.state == .merged }
            .sorted { ($0.mergedAt ?? .distantPast) > ($1.mergedAt ?? .distantPast) }
        return Self(open: open, merged: Array(merged.prefix(recent)), deploys: try await runs)
    }

    /// Any failure fails; otherwise anything still running is pending; otherwise success.
    public static func fold(_ outcomes: [RunOutcome]) -> RunOutcome? {
        guard !outcomes.isEmpty else { return nil }
        if outcomes.contains(.failure) { return .failure }
        if outcomes.contains(.pending) { return .pending }
        return .success
    }

    /// Whether anything is still moving, so the screen can poll faster.
    public var isBusy: Bool {
        open.contains { $0.checks == .pending } || deploys.contains { $0.outcome == .pending }
    }
}
