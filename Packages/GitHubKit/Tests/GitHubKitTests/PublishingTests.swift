import Foundation
import Testing
@testable import GitHubKit

@Suite("Checks, merging and deploys (recorded responses)")
struct PublishingTests {
    static let repoPath = GitHubClientTests.repoPath

    func client(_ exchanges: [RecordedTransport.Exchange]) -> (GitHubClient, RecordedTransport) {
        let transport = RecordedTransport(exchanges)
        return (GitHubClient(token: "github_pat_test", transport: transport), transport)
    }

    @Test("Check runs fold status and conclusion into one outcome")
    func checkRuns() async throws {
        let sha = "d267ec9e81"
        let (client, transport) = client([.init("GET", "\(Self.repoPath)/commits/\(sha)/check-runs", recording: "check-runs")])
        let runs = try await client.checkRuns(ref: sha)
        let byName = Dictionary(runs.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(byName["Validate Spelling"]?.outcome == .failure)
        #expect(byName["Validate Spelling"]?.annotationCount == 8)
        #expect(byName["Validate Build"]?.outcome == .success)
        #expect(byName["Validate PR Title"]?.completedAt != nil)
        #expect(transport.requests.first?.url?.query() == "per_page=100")
    }

    @Test("Annotations carry cspell's words with their lines")
    func annotations() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/check-runs/82744195748/annotations", recording: "check-annotations")])
        let notes = try await client.annotations(checkRunID: 82744195748)
        #expect(notes.count == 8)
        #expect(notes.first?.path == ".github")
        let word = try #require(notes.first { $0.message == "Unknown word (Runna)" })
        #expect(word.path == "_posts/2025-10-22-Chicago-Marathon-Race-Report.md")
        #expect(word.line == 20)
        #expect(word.column == 193)
        #expect(word.level == "warning")
    }

    @Test("Ready for review and auto-merge send the PR's node id")
    func readyAndAutoMerge() async throws {
        let (client, transport) = client([
            .init("POST", "/graphql", recording: "ready-for-review"),
            .init("POST", "/graphql", recording: "auto-merge"),
            .init("POST", "/graphql", recording: "auto-merge-clean"),
        ])
        try await client.markReadyForReview(pullRequestID: "PR_1")
        try await client.enableAutoMerge(pullRequestID: "PR_1", commitHeadline: "feat: Hello (#101)")
        await #expect(throws: GitHubError.pullRequestIsClean) {
            try await client.enableAutoMerge(pullRequestID: "PR_1", commitHeadline: "feat: Hello (#101)")
        }
        #expect(transport.requests[0].variables["id"] as? String == "PR_1")
        #expect(transport.requests[1].variables["headline"] as? String == "feat: Hello (#101)")
        #expect((transport.requests[1].json["query"] as? String)?.contains("mergeMethod: SQUASH") == true)
    }

    @Test("Squash merge sends the title and the head it expects, and returns the merge commit")
    func merge() async throws {
        let (client, transport) = client([
            .init("PUT", "\(Self.repoPath)/pulls/101/merge", recording: "pull-merge"),
            .init("PUT", "\(Self.repoPath)/pulls/101/merge", status: 405, recording: "pull-merge-not-mergeable"),
        ])
        let sha = try await client.mergePullRequest(number: 101, commitTitle: "feat: Hello (#101)", sha: "abc")
        #expect(sha == "5c0ffee5c0ffee5c0ffee5c0ffee5c0ffee5c0ff")
        let body = transport.requests[0].json
        #expect(body["merge_method"] as? String == "squash")
        #expect(body["commit_title"] as? String == "feat: Hello (#101)")
        #expect(body["sha"] as? String == "abc")
        await #expect(throws: GitHubError.http(status: 405, message: "Pull Request is not mergeable")) {
            _ = try await client.mergePullRequest(number: 101, commitTitle: "t", sha: "abc")
        }
    }

    @Test("A pull request reports auto-merge, and its merge commit only once merged")
    func autoMergeAndMergeCommit() async throws {
        let (client, _) = client([
            .init("GET", "\(Self.repoPath)/pulls/101", recording: "pull-auto-merge"),
            .init("GET", "\(Self.repoPath)/pulls/100", recording: "pull-merged"),
        ])
        let open = try await client.pullRequest(number: 101)
        #expect(open.autoMergeEnabled)
        #expect(open.mergeCommitSHA == nil)
        let merged = try await client.pullRequest(number: 100)
        #expect(!merged.autoMergeEnabled)
        #expect(merged.mergeCommitSHA == "3591926d7fd1c12d70869c4ceba7ded4aec08a27")
    }

    @Test("Deploy runs for a merge commit")
    func deployRuns() async throws {
        let sha = "03939d5d8f3c84fcf404edec190ba1158f3e43e1"
        let (client, transport) = client([.init("GET", "\(Self.repoPath)/actions/workflows/jekyll_deploy.yml/runs", recording: "deploy-runs")])
        let runs = try await client.workflowRuns(workflowFile: "jekyll_deploy.yml", headSHA: sha)
        #expect(runs.count == 1)
        #expect(runs.first?.outcome == .success)
        #expect(runs.first?.headSHA == sha)
        let started = try #require(runs.first?.startedAt), updated = try #require(runs.first?.updatedAt)
        #expect(updated.timeIntervalSince(started) == 61)
        #expect(transport.requests.first?.url?.query() == "head_sha=\(sha)&per_page=10")
    }

    @Test("Compare: whether one commit includes another")
    func compare() async throws {
        let older = "03939d5d8f3c84fcf404edec190ba1158f3e43e1", newer = "bc29c07"
        let (client, transport) = client([
            .init("GET", "\(Self.repoPath)/compare/\(older)...\(newer)", recording: "compare-ahead"),
            .init("GET", "\(Self.repoPath)/compare/\(newer)...\(older)", recording: "compare-behind"),
        ])
        let ahead = try await client.compare(base: older, head: newer)
        #expect(ahead == .ahead)
        #expect(ahead.headIncludesBase)
        let behind = try await client.compare(base: newer, head: older)
        #expect(behind == .behind)
        #expect(!behind.headIncludesBase)
        #expect(transport.requests.first?.url?.query() == "per_page=1")
    }
}
