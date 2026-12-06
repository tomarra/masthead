import Foundation
import GitHubKit
import Testing
@testable import SyncEngine

struct ActivityTests {
    @Test func foldsChecksAndListsMergesAndDeploys() async throws {
        let github = InMemoryGitHub()
        // Each branch gets its own head, so each PR has its own checks.
        for (index, branch) in ["post/a", "post/b", "chore/c"].enumerated() {
            _ = try await github.createBranch(branch, from: InMemoryGitHub.mainOid)
            _ = github.push(to: branch, set: ["f\(index).md": "\(index)"])
        }
        let failing = github.openPR(title: "feat: failing", head: "post/a")
        let running = github.openPR(title: "feat: running", head: "post/b")
        let done = github.openPR(title: "chore: done", head: "chore/c", draft: false)
        github.setChecks([CheckRun(id: 1, name: "Build", outcome: .success), CheckRun(id: 2, name: "Spelling", outcome: .failure)], on: failing.headSHA)
        github.setChecks([CheckRun(id: 3, name: "Build", outcome: .pending)], on: running.headSHA)
        let sha = try await github.mergePullRequest(number: done.number, commitTitle: "chore: done", sha: done.headSHA)
        github.setDeploys([WorkflowRun(id: 9, headSHA: sha, outcome: .failure, htmlURL: URL(string: "https://github.com")!)], for: sha)

        let snapshot = try await ActivitySnapshot.load(from: github)
        #expect(snapshot.open.map(\.pullRequest.number).sorted() == [failing.number, running.number])
        #expect(snapshot.open.first { $0.id == failing.number }?.checks == .failure)
        #expect(snapshot.open.first { $0.id == running.number }?.checks == .pending)
        #expect(snapshot.merged.map(\.number) == [done.number])
        #expect(snapshot.merged.first?.mergedAt != nil)
        #expect(snapshot.deploys.map(\.id) == [9])
        #expect(snapshot.isBusy)
    }

    @Test func foldTreatsNeutralAsPassingAndNoneAsUnknown() {
        #expect(ActivitySnapshot.fold([]) == nil)
        #expect(ActivitySnapshot.fold([.success, .neutral]) == .success)
        #expect(ActivitySnapshot.fold([.pending, .success]) == .pending)
        #expect(ActivitySnapshot.fold([.pending, .failure]) == .failure)
    }
}
