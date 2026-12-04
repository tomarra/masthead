import Foundation
import GitHubKit
import Observation
import SyncEngine

/// Site › Activity: open PRs and their checks, recent merges, recent deploys.
@MainActor
@Observable
final class ActivityFeed {
    private(set) var snapshot: ActivitySnapshot?
    private(set) var isLoading = false
    private(set) var problem: String?
    private(set) var updatedAt: Date?
    /// Deploy runs asked to run again, so their button doesn't offer it twice.
    private(set) var rerunning: Set<Int> = []

    private let source: (any ActivitySource)?

    /// `source` nil: nothing to show (no sign-in).
    init(source: (any ActivitySource)?) {
        self.source = source
    }

    var isAvailable: Bool { source != nil }

    /// Faster while checks or a deploy are running; ETags make an unchanged poll free.
    var pollInterval: Duration { snapshot?.isBusy == true ? .seconds(15) : .seconds(60) }

    func refresh() async {
        guard let source, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            snapshot = try await ActivitySnapshot.load(from: source)
            updatedAt = .now
            problem = nil
            rerunning = rerunning.filter { id in snapshot?.deploys.contains { $0.id == id && $0.outcome == .failure } == true }
        } catch {
            problem = Self.describe(error)
        }
    }

    func rerun(_ run: WorkflowRun) async {
        guard let source else { return }
        do {
            try await source.rerunFailedJobs(runID: run.id)
            rerunning.insert(run.id)
            problem = nil
        } catch {
            problem = Self.describe(error)
        }
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case GitHubError.rateLimited(let resetAt):
            if let resetAt { "GitHub's rate limit was hit. Activity updates again after \(resetAt.formatted(date: .omitted, time: .shortened))." }
            else { "GitHub's rate limit was hit. Activity will try again shortly." }
        case GitHubError.unauthorized: "The token was refused. Check it in Settings › Account."
        case GitHubError.forbidden: "The token can't read this. It needs Pull requests and Actions access."
        case let error as URLError where error.code == .notConnectedToInternet: "You're offline. Activity updates when you're back online."
        default: error.localizedDescription
        }
    }
}
