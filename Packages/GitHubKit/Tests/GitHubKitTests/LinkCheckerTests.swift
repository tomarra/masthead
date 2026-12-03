import Foundation
import Testing
@testable import GitHubKit

@Suite("Link checker: report issues and workflow dispatch (recorded responses)")
struct LinkCheckerTests {
    static let repoPath = GitHubClientTests.repoPath

    func client(_ exchanges: [RecordedTransport.Exchange]) -> (GitHubClient, RecordedTransport) {
        let transport = RecordedTransport(exchanges)
        return (GitHubClient(token: "github_pat_test", transport: transport), transport)
    }

    @Test("Open report issues, by label, with their markdown bodies")
    func reportIssues() async throws {
        let (client, transport) = client([.init("GET", "\(Self.repoPath)/issues", recording: "issues-link-report")])
        let issues = try await client.issues(labels: ["automated issue"])
        let issue = try #require(issues.first)
        #expect(issues.count == 1)
        #expect(issue.number == 101)
        #expect(issue.title == "Link Checker Report")
        #expect(issue.state == .open)
        #expect(issue.labels == ["report", "automated issue"])
        #expect(issue.body.hasPrefix("# Summary"))
        #expect(issue.body.contains("### Timeouts in _posts/2025-01-26-New-Website-Design.md"))
        #expect(issue.createdAt == (try Date("2026-11-29T04:55:25Z", strategy: .iso8601)))
        let query = try #require(transport.requests.first?.url?.query(percentEncoded: true))
        #expect(query == "labels=automated%20issue&state=open&sort=created&direction=desc&per_page=100")
    }

    @Test("Pull requests in the issues list are left out; a null body reads as empty")
    func pullRequestsLeftOut() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/issues", recording: "issues-with-pull")])
        let issues = try await client.issues(labels: ["automated issue", "report"], state: .all)
        #expect(issues.map(\.number) == [101])
        #expect(issues.first?.body == "")
    }

    @Test("Run checker now dispatches the workflow on main")
    func dispatch() async throws {
        let (client, transport) = client([
            .init("POST", "\(Self.repoPath)/actions/workflows/site_link_check.yaml/dispatches", status: 204, recording: nil),
            .init("POST", "\(Self.repoPath)/actions/workflows/site_link_check.yaml/dispatches", status: 403, recording: "dispatch-forbidden"),
        ])
        try await client.dispatchWorkflow("site_link_check.yaml")
        #expect(transport.requests[0].json["ref"] as? String == "main")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Content-Type") == "application/json")
        await #expect(throws: GitHubError.forbidden(message: "Resource not accessible by personal access token")) {
            try await client.dispatchWorkflow("site_link_check.yaml")
        }
        #expect(transport.isExhausted)
    }
}
