import Foundation
import Testing
@testable import GitHubKit

@Suite("GitHub client (recorded responses)")
struct GitHubClientTests {
    static let mainSHA = "3591926d7fd1c12d70869c4ceba7ded4aec08a27"
    static let repoPath = "/repos/tomarra/tomarra.github.io"
    static let branch = "post/2026-12-02-Hello-From-Masthead"

    func client(_ exchanges: [RecordedTransport.Exchange]) -> (GitHubClient, RecordedTransport) {
        let transport = RecordedTransport(exchanges)
        return (GitHubClient(token: "github_pat_test", transport: transport), transport)
    }

    @Test("Reads main's head and authenticates every request")
    func branchHead() async throws {
        let (client, transport) = client([.init("GET", "\(Self.repoPath)/git/ref/heads/main", recording: "ref-main", headers: [
            "x-ratelimit-limit": "5000", "x-ratelimit-remaining": "4990", "x-ratelimit-reset": "1796240000",
        ])])
        #expect(try await client.branchHead("main") == Self.mainSHA)

        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer github_pat_test")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(await client.rateLimit == RateLimit(limit: 5000, remaining: 4990, resetAt: Date(timeIntervalSince1970: 1_796_240_000)))
    }

    @Test("Branch names keep their slashes in ref paths")
    func refPath() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/git/ref/heads/post/2026-06-22-2026-Happy-Valley-70.3", recording: "ref-main")])
        _ = try await client.branchHead("post/2026-06-22-2026-Happy-Valley-70.3")
    }

    @Test("A missing branch is notFound")
    func missingBranch() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/git/ref/heads/no-such-branch", status: 404, recording: "ref-missing")])
        await #expect(throws: GitHubError.notFound) { try await client.branchHead("no-such-branch") }
    }

    @Test("Reads main's _posts tree in one GraphQL call")
    func postsTree() async throws {
        let (client, transport) = client([.init("POST", "/graphql", recording: "tree-posts")])
        let tree = try #require(try await client.tree(path: "_posts"))
        #expect(tree.oid == "f83ea844a0fbd18b38e8eebbc0e213e7b32f3fba")
        #expect(tree.entries.count == 78)
        #expect(tree.entries.allSatisfy { $0.type == "blob" && $0.path.hasPrefix("_posts/") && $0.name.hasSuffix(".md") })
        #expect(tree.entries.contains { $0.name == "2026-06-22-2026-Happy-Valley-70.3.md" })

        let variables = try #require(transport.requests.first?.variables)
        #expect(variables["owner"] as? String == "tomarra")
        #expect(variables["name"] as? String == "tomarra.github.io")
        #expect(variables["expression"] as? String == "main:_posts")
    }

    @Test("A missing tree is nil, not an error")
    func missingTree() async throws {
        let (client, _) = client([.init("POST", "/graphql", recording: "tree-missing")])
        #expect(try await client.tree(path: "_nope") == nil)
    }

    @Test("Reads a post's text")
    func blob() async throws {
        let (client, transport) = client([.init("POST", "/graphql", recording: "blob-artemis")])
        let blob = try #require(try await client.blob(path: "_posts/2026-04-12-Artemis-II.md"))
        #expect(blob.text?.hasPrefix("---\nlayout: post\ntitle: I Finally Got to Watch a Moon Mission\n") == true)
        #expect(blob.byteSize == blob.text?.utf8.count)
        #expect(transport.requests.first?.variables["expression"] as? String == "main:_posts/2026-04-12-Artemis-II.md")
    }

    @Test("Fetches many post texts by blob oid in one batched call")
    func blobsBatch() async throws {
        let (client, transport) = client([.init("POST", "/graphql", recording: "blobs-batch")])
        let oids = [
            "2432f2667157b98b56a48c52e88251e5e018e0c5",
            "064cdb07fb499424994025aea3133cf97442abfb",
            "ba2cd019a15c76de8bd33015f7e791ccb87d8e5a",
            "0000000000000000000000000000000000000001",  // doesn't exist: left out
        ]
        let blobs = try await client.blobs(oids: oids)
        #expect(blobs.count == 3)
        #expect(blobs["ba2cd019a15c76de8bd33015f7e791ccb87d8e5a"]?.text?.hasPrefix("---\nlayout: post\ntitle: I Finally Got") == true)
        #expect(blobs["2432f2667157b98b56a48c52e88251e5e018e0c5"]?.text?.contains("GitHub for Mac") == true)

        let query = try #require(transport.requests.first?.json["query"] as? String)
        for (i, oid) in oids.sorted().enumerated() {
            #expect(query.contains("b\(i): object(oid: \"\(oid)\")"))
        }
    }

    @Test("Blob batches split at the batch size")
    func blobsSplit() async throws {
        let (client, transport) = client([
            .init("POST", "/graphql", recording: "blobs-batch"),
            .init("POST", "/graphql", recording: "blobs-batch"),
        ])
        let oids = ["2432f2667157b98b56a48c52e88251e5e018e0c5", "064cdb07fb499424994025aea3133cf97442abfb", "ba2cd019a15c76de8bd33015f7e791ccb87d8e5a"]
        _ = try await client.blobs(oids: oids, batchSize: 2)
        #expect(transport.requests.count == 2)
        #expect(transport.isExhausted)
    }

    @Test("Oids are validated before they go into a query")
    func blobsRejectBadOid() async {
        let (client, transport) = client([])
        await #expect(throws: GitHubError.self) { try await client.blobs(oids: ["\") { evil }"]) }
        #expect(transport.requests.isEmpty)
    }

    @Test("Creates a branch from a commit")
    func createBranch() async throws {
        let (client, transport) = client([.init("POST", "\(Self.repoPath)/git/refs", status: 201, recording: "create-ref")])
        #expect(try await client.createBranch(Self.branch, from: Self.mainSHA) == Self.mainSHA)
        let body = try #require(transport.requests.first?.json)
        #expect(body["ref"] as? String == "refs/heads/\(Self.branch)")
        #expect(body["sha"] as? String == Self.mainSHA)
    }

    @Test("An existing branch is reported as branchExists")
    func branchExists() async throws {
        let (client, _) = client([.init("POST", "\(Self.repoPath)/git/refs", status: 422, recording: "create-ref-exists")])
        await #expect(throws: GitHubError.branchExists) { try await client.createBranch(Self.branch, from: Self.mainSHA) }
    }

    @Test("Commits text and images together with createCommitOnBranch")
    func commit() async throws {
        let (client, transport) = client([.init("POST", "/graphql", recording: "commit")])
        let image = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0xFF])
        let commit = try await client.commit(
            to: Self.branch,
            expectedHeadOid: Self.mainSHA,
            headline: "feat: Hello From Masthead",
            additions: [
                FileAddition(path: "_posts/2026-12-02-Hello-From-Masthead.md", text: "---\nlayout: post\n---\n"),
                FileAddition(path: "images/posts/2026_Hello.webp", contents: image),
            ],
            deletions: ["_posts/2026-12-01-Hello-From-Masthead.md"]
        )
        #expect(commit.oid == "7b1e0c3c2f5a4d8e9f60718293a4b5c6d7e8f901")

        let request = try #require(transport.requests.first)
        #expect((request.json["query"] as? String)?.contains("createCommitOnBranch(input: $input)") == true)
        let input = try #require(request.variables["input"] as? [String: Any])
        let branch = try #require(input["branch"] as? [String: String])
        #expect(branch == ["repositoryNameWithOwner": "tomarra/tomarra.github.io", "branchName": Self.branch])
        #expect(input["expectedHeadOid"] as? String == Self.mainSHA)
        #expect((input["message"] as? [String: String]) == ["headline": "feat: Hello From Masthead"])

        let changes = try #require(input["fileChanges"] as? [String: Any])
        let additions = try #require(changes["additions"] as? [[String: String]])
        #expect(additions.map { $0["path"] } == ["_posts/2026-12-02-Hello-From-Masthead.md", "images/posts/2026_Hello.webp"])
        #expect(additions.map { Data(base64Encoded: $0["contents"]!) } == [Data("---\nlayout: post\n---\n".utf8), image])
        #expect((changes["deletions"] as? [[String: String]]) == [["path": "_posts/2026-12-01-Hello-From-Masthead.md"]])
    }

    @Test("A moved branch head fails as staleHead instead of overwriting")
    func staleHead() async throws {
        let (client, _) = client([.init("POST", "/graphql", recording: "commit-stale")])
        await #expect {
            try await client.commit(to: Self.branch, expectedHeadOid: "0000000000000000000000000000000000000000", headline: "fix: x",
                                    additions: [FileAddition(path: "a.md", text: "a")])
        } throws: { error in
            guard case GitHubError.staleHead(let message) = error else { return false }
            return message.contains("Pull and try again")
        }
    }

    @Test("Opens a draft pull request")
    func openDraftPR() async throws {
        let (client, transport) = client([.init("POST", "\(Self.repoPath)/pulls", status: 201, recording: "pull-create")])
        let pr = try await client.openPullRequest(title: "feat: Hello From Masthead", head: Self.branch, body: "Drafted in Masthead.")
        #expect(pr.number == 101)
        #expect(pr.isDraft)
        #expect(pr.nodeID == "PR_kwDOBYI3ps6qiLmH")
        #expect(pr.headRef == Self.branch)
        #expect(pr.htmlURL.absoluteString == "https://github.com/tomarra/tomarra.github.io/pull/101")

        let body = try #require(transport.requests.first?.json)
        #expect(body["draft"] as? Bool == true)
        #expect(body["title"] as? String == "feat: Hello From Masthead")
        #expect(body["head"] as? String == Self.branch)
        #expect(body["base"] as? String == "main")
    }

    @Test("First sync end to end: head → branch → commit → draft PR")
    func firstSync() async throws {
        let (client, transport) = client([
            .init("GET", "\(Self.repoPath)/git/ref/heads/main", recording: "ref-main"),
            .init("POST", "\(Self.repoPath)/git/refs", status: 201, recording: "create-ref"),
            .init("POST", "/graphql", recording: "commit"),
            .init("POST", "\(Self.repoPath)/pulls", status: 201, recording: "pull-create"),
        ])
        let head = try await client.branchHead("main")
        try await client.createBranch(Self.branch, from: head)
        let commit = try await client.commit(to: Self.branch, expectedHeadOid: head, headline: "feat: Hello From Masthead",
                                             additions: [FileAddition(path: "_posts/2026-12-02-Hello-From-Masthead.md", text: "---\n---\n")])
        let pr = try await client.openPullRequest(title: "feat: Hello From Masthead", head: Self.branch)
        #expect(pr.headSHA == commit.oid)
        #expect(transport.isExhausted)
    }

    @Test("A bad token is unauthorized")
    func unauthorized() async throws {
        let (client, _) = client([.init("GET", Self.repoPath, status: 401, recording: "unauthorized")])
        await #expect(throws: GitHubError.unauthorized) { try await client.repositoryAccess() }
    }

    @Test("An exhausted rate limit is reported with its reset time")
    func rateLimited() async throws {
        let (client, _) = client([.init("GET", "\(Self.repoPath)/git/ref/heads/main", status: 403, recording: nil, headers: [
            "x-ratelimit-limit": "5000", "x-ratelimit-remaining": "0", "x-ratelimit-reset": "1796240000",
        ])])
        await #expect(throws: GitHubError.rateLimited(resetAt: Date(timeIntervalSince1970: 1_796_240_000))) {
            try await client.branchHead("main")
        }
    }

    @Test("A secondary rate limit without Retry-After pauses for a minute instead of reading as forbidden")
    func secondaryRateLimit() async throws {
        let start = Date(timeIntervalSince1970: 1_796_240_000)
        let transport = RecordedTransport([.init("GET", "\(Self.repoPath)/git/ref/heads/main", status: 403, recording: "secondary-rate-limit", headers: [
            "x-ratelimit-limit": "5000", "x-ratelimit-remaining": "4990", "x-ratelimit-reset": "1796243600",
        ])])
        let client = GitHubClient(token: "github_pat_test", transport: transport, now: { start })
        await #expect(throws: GitHubError.rateLimited(resetAt: start.addingTimeInterval(60))) {
            try await client.branchHead("main")
        }
        // Paused: the next call doesn't go out at all.
        await #expect(throws: GitHubError.rateLimited(resetAt: start.addingTimeInterval(60))) {
            try await client.branchHead("main")
        }
        #expect(transport.requests.count == 1)
    }

    @Test("GraphQL's RATE_LIMITED error is a rate limit, not a GraphQL failure")
    func graphQLRateLimit() async throws {
        let start = Date(timeIntervalSince1970: 1_796_240_000)
        let transport = RecordedTransport([.init("POST", "/graphql", recording: "graphql-rate-limited", headers: [
            "x-ratelimit-limit": "5000", "x-ratelimit-remaining": "0", "x-ratelimit-reset": "1796241000",
        ])])
        let client = GitHubClient(token: "github_pat_test", transport: transport, now: { start })
        await #expect(throws: GitHubError.rateLimited(resetAt: Date(timeIntervalSince1970: 1_796_241_000))) {
            try await client.tree(path: "_posts")
        }
    }

    @Test("Repository access reports push rights and token expiry")
    func access() async throws {
        let (client, _) = client([.init("GET", Self.repoPath, recording: "repo", headers: [
            "github-authentication-token-expiration": "2027-12-01 18:00:00 UTC",
        ])])
        let access = try await client.repositoryAccess()
        #expect(access.nameWithOwner == "tomarra/tomarra.github.io")
        #expect(access.defaultBranch == "main")
        #expect(access.canPush)
        #expect(access.tokenExpiresAt == Date(timeIntervalSince1970: 1_827_684_000))
    }

    @Test("Token expiry header formats", arguments: [
        ("2027-12-01 18:00:00 UTC", 1_827_684_000.0),
        ("2027-12-01 12:00:00 -0600", 1_827_684_000.0),
    ])
    func expiryFormats(header: String, epoch: Double) {
        #expect(GitHubClient.parseTokenExpiration(header) == Date(timeIntervalSince1970: epoch))
    }
}
