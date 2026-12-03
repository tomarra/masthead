import Foundation
import Testing
@testable import GitHubKit

@Suite("Pull requests (recorded responses)")
struct PullRequestTests {
    static let repoPath = GitHubClientTests.repoPath
    static let branch = GitHubClientTests.branch

    func client(_ exchanges: [RecordedTransport.Exchange]) -> (GitHubClient, RecordedTransport) {
        let transport = RecordedTransport(exchanges)
        return (GitHubClient(token: "github_pat_test", transport: transport), transport)
    }

    @Test("Lists open pull requests against main")
    func openList() async throws {
        let (client, transport) = client([.init("GET", "\(Self.repoPath)/pulls", recording: "pulls-open")])
        let prs = try await client.openPullRequests()
        #expect(prs.map(\.number) == [102, 101])
        #expect(prs.allSatisfy { $0.state == .open })
        let draft = try #require(prs.last)
        #expect(draft.isDraft)
        #expect(draft.headRef == Self.branch)
        #expect(transport.requests.first?.url?.query() == "state=open&base=main&per_page=100")
    }

    @Test("A merged pull request reads as merged")
    func merged() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/pulls/100", recording: "pull-merged")])
        let pr = try await client.pullRequest(number: 100)
        #expect(pr.state == .merged)
        #expect(pr.headRef == "fix/link-redirects")
    }

    @Test("Files leave out removed paths")
    func files() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/pulls/100/files", recording: "pull-files")])
        let files = try await client.pullRequestFiles(number: 100)
        #expect(files.count == 30)
        #expect(files.contains("_posts/2011-06-22-GitHub-for-Mac.md"))
    }

    @Test("Renames a pull request")
    func rename() async throws {
        let (client, transport) = client([.init("PATCH", "\(Self.repoPath)/pulls/101", recording: "pull-update")])
        let pr = try await client.updatePullRequest(number: 101, title: "feat: Hello Again From Masthead")
        #expect(pr.title == "feat: Hello Again From Masthead")
        #expect(transport.requests.first?.json as? [String: String] == ["title": "feat: Hello Again From Masthead"])
    }

    @Test("Closes a pull request and deletes its branch")
    func close() async throws {
        let (client, transport) = client([
            .init("PATCH", "\(Self.repoPath)/pulls/101", recording: "pull-close"),
            .init("DELETE", "\(Self.repoPath)/git/refs/heads/\(Self.branch)", status: 204, recording: nil),
        ])
        #expect(try await client.closePullRequest(number: 101).state == .closed)
        try await client.deleteBranch(Self.branch)
        #expect(transport.requests.first?.json as? [String: String] == ["state": "closed"])
        #expect(transport.isExhausted)
    }

    @Test("Deleting a branch that's already gone succeeds")
    func deleteMissing() async throws {
        let (client, _) = client([.init("DELETE", "\(Self.repoPath)/git/refs/heads/gone", status: 422, recording: "create-ref-exists")])
        try await client.deleteBranch("gone")
    }

    @Test("A second PR for the same branch is pullRequestExists")
    func exists() async throws {
        let (client, _) = client([.init("POST", "\(Self.repoPath)/pulls", status: 422, recording: "pull-create-exists")])
        await #expect(throws: GitHubError.pullRequestExists) {
            try await client.openPullRequest(title: "feat: Hello", head: Self.branch)
        }
    }
}
