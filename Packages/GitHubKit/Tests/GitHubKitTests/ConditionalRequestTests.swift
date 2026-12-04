import Foundation
import Testing
@testable import GitHubKit

struct ConditionalRequestTests {
    @Test func unchangedGETsReplayTheCachedBodyFromA304() async throws {
        let transport = ScriptedTransport(responses: [
            (200, ["ETag": "\"v1\""], "[]"),
            (304, [:], ""),
        ])
        let client = GitHubClient(token: "t", transport: transport)
        #expect(try await client.openPullRequests().isEmpty)
        #expect(try await client.openPullRequests().isEmpty)
        let sent = transport.requests
        #expect(sent.count == 2)
        #expect(sent[0].value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(sent[1].value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
    }

    @Test func aSpentLimitPausesRequestsUntilReset() async throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let clock = Clock(start)
        let reset = start.addingTimeInterval(600)
        let transport = ScriptedTransport(responses: [
            (403, ["x-ratelimit-limit": "5000", "x-ratelimit-remaining": "0",
                   "x-ratelimit-reset": String(Int(reset.timeIntervalSince1970))], "{\"message\":\"API rate limit exceeded\"}"),
            (200, [:], "[]"),
        ])
        let client = GitHubClient(token: "t", transport: transport, now: { clock.now })
        await #expect(throws: GitHubError.rateLimited(resetAt: reset)) { try await client.openPullRequests() }
        // Still paused: fails without asking GitHub.
        await #expect(throws: GitHubError.rateLimited(resetAt: reset)) { try await client.openPullRequests() }
        #expect(transport.requests.count == 1)
        clock.now = reset.addingTimeInterval(1)
        #expect(try await client.openPullRequests().isEmpty)
        #expect(transport.requests.count == 2)
    }

    @Test func secondaryLimitsHonorRetryAfter() async throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let transport = ScriptedTransport(responses: [(403, ["retry-after": "30"], "{\"message\":\"secondary rate limit\"}")])
        let client = GitHubClient(token: "t", transport: transport, now: { start })
        await #expect(throws: GitHubError.rateLimited(resetAt: start.addingTimeInterval(30))) { try await client.openPullRequests() }
    }

    @Test func recentMergesCarryTheirMergeDate() async throws {
        let json = """
        [{"number":7,"node_id":"n","html_url":"https://github.com/x/y/pull/7","title":"feat: a","state":"closed",
          "merged_at":"2026-12-01T10:00:00Z","merge_commit_sha":"abc","head":{"ref":"post/a","sha":"1"},"base":{"ref":"main","sha":"2"}},
         {"number":6,"node_id":"m","html_url":"https://github.com/x/y/pull/6","title":"chore: b","state":"closed",
          "merged_at":null,"head":{"ref":"chore/b","sha":"3"},"base":{"ref":"main","sha":"2"}}]
        """
        let transport = ScriptedTransport(responses: [(200, [:], json)])
        let prs = try await GitHubClient(token: "t", transport: transport).recentlyClosedPullRequests()
        #expect(prs.map(\.state) == [.merged, .closed])
        #expect(prs[0].mergedAt == ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
        #expect(transport.requests[0].url?.query?.contains("state=closed") == true)
    }
}

private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

private final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(Int, [String: String], String)]
    private(set) var requests: [URLRequest] = []

    init(responses: [(Int, [String: String], String)]) { self.responses = responses }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, headers, body) = lock.withLock {
            requests.append(request)
            return responses.removeFirst()
        }
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}
