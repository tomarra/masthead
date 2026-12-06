import Foundation

/// Token-authenticated GitHub REST and GraphQL client for one repository.
public actor GitHubClient {
    public let repository: Repository
    private let token: String
    private let transport: any HTTPTransport
    private let apiURL: URL

    /// The most recent rate-limit headers seen, for the polling budget.
    public private(set) var rateLimit: RateLimit?
    /// After GitHub says the limit is spent, requests fail here until this time instead of asking again.
    public private(set) var pausedUntil: Date?
    /// The last ETag and body of each GET, so polling an unchanged URL gets a 304, which GitHub
    /// doesn't count against the rate limit.
    private var conditional: [String: (etag: String, body: Foundation.Data)] = [:]
    static let conditionalCapacity = 256
    private let now: @Sendable () -> Date
    /// Called whenever GitHub answers 401: the token was revoked, expired or replaced.
    private let onUnauthorized: (@Sendable () -> Void)?

    public init(
        token: String,
        repository: Repository = .site,
        transport: any HTTPTransport = URLSessionTransport(),
        apiURL: URL = URL(string: "https://api.github.com")!,
        now: @escaping @Sendable () -> Date = { .now },
        onUnauthorized: (@Sendable () -> Void)? = nil
    ) {
        self.now = now
        self.onUnauthorized = onUnauthorized
        self.token = token
        self.repository = repository
        self.transport = transport
        self.apiURL = apiURL
    }

    // MARK: Account

    /// Checks the token against the repo: does it see it, can it push, when does it expire.
    public func repositoryAccess() async throws -> RepositoryAccess {
        struct Response: Decodable {
            struct Permissions: Decodable { let push: Bool? }
            let full_name: String
            let default_branch: String
            let permissions: Permissions?
        }
        let (body, response) = try await rest("GET", repoPath(""))
        let repo = try decode(Response.self, body)
        return RepositoryAccess(
            nameWithOwner: repo.full_name,
            defaultBranch: repo.default_branch,
            canPush: repo.permissions?.push ?? false,
            tokenExpiresAt: Self.parseTokenExpiration(response.value(forHTTPHeaderField: "github-authentication-token-expiration"))
        )
    }

    // MARK: Reading

    /// The commit a branch points to.
    public func branchHead(_ branch: String) async throws -> String {
        struct Ref: Decodable {
            struct Object: Decodable { let sha: String }
            let object: Object
        }
        let (body, _) = try await rest("GET", repoPath("/git/ref/heads/\(Self.escapeRef(branch))"))
        return try decode(Ref.self, body).object.sha
    }

    /// A directory's entries, such as `main:_posts`. Returns nil if the path doesn't exist.
    public func tree(ref: String = "main", path: String) async throws -> Tree? {
        struct Data: Decodable {
            struct Repo: Decodable {
                struct Object: Decodable { let oid: String; let entries: [TreeEntry]? }
                let object: Object?
            }
            let repository: Repo
        }
        let query = """
        query($owner: String!, $name: String!, $expression: String!) {
          repository(owner: $owner, name: $name) {
            object(expression: $expression) { ... on Tree { oid entries { name path type oid } } }
          }
        }
        """
        let data: Data = try await graphQL(query, variables: objectVariables(ref: ref, path: path))
        guard let object = data.repository.object, let entries = object.entries else { return nil }
        return Tree(oid: object.oid, entries: entries)
    }

    /// Binary preview bytes from an immutable Git blob, through the authenticated client.
    public func binaryBlob(oid: String) async throws -> Foundation.Data {
        guard Self.isObjectID(oid) else { throw GitHubError.unexpectedResponse("Invalid blob identifier") }
        struct Response: Decodable { let encoding: String; let content: String; let size: Int }
        let (body, _) = try await rest("GET", repoPath("/git/blobs/\(oid)"))
        let blob = try decode(Response.self, body)
        guard blob.encoding == "base64", blob.size <= 20_000_000,
              let data = Foundation.Data(base64Encoded: blob.content, options: .ignoreUnknownCharacters), data.count == blob.size else {
            throw GitHubError.unexpectedResponse("Unsupported binary blob")
        }
        return data
    }

    /// One file's text at a ref. Returns nil if the path doesn't exist.
    public func blob(ref: String = "main", path: String) async throws -> Blob? {
        struct Data: Decodable {
            struct Repo: Decodable {
                struct Object: Decodable { let oid: String; let byteSize: Int?; let isBinary: Bool?; let text: String? }
                let object: Object?
            }
            let repository: Repo
        }
        let query = """
        query($owner: String!, $name: String!, $expression: String!) {
          repository(owner: $owner, name: $name) {
            object(expression: $expression) { ... on Blob { oid byteSize isBinary text } }
          }
        }
        """
        let data: Data = try await graphQL(query, variables: objectVariables(ref: ref, path: path))
        guard let object = data.repository.object, let size = object.byteSize else { return nil }
        return Blob(oid: object.oid, byteSize: size, text: object.isBinary == true ? nil : object.text)
    }

    /// File texts by blob oid, fetched in batches of aliased GraphQL lookups. Oids that don't exist
    /// are left out. Blob oids never change meaning, so callers can cache the results forever.
    public func blobs(oids: [String], batchSize: Int = 50) async throws -> [String: Blob] {
        struct Object: Decodable { let oid: String; let byteSize: Int?; let isBinary: Bool?; let text: String? }
        struct Data: Decodable { let repository: [String: Object?] }

        for oid in oids where !Self.isObjectID(oid) {
            throw GitHubError.unexpectedResponse("not a git object id: \(oid)")
        }
        var result: [String: Blob] = [:]
        let unique = Array(Set(oids)).sorted()
        for start in stride(from: 0, to: unique.count, by: max(1, batchSize)) {
            let batch = unique[start..<min(start + batchSize, unique.count)]
            let lookups = batch.enumerated().map { i, oid in
                "b\(i): object(oid: \"\(oid)\") { ... on Blob { oid byteSize isBinary text } }"
            }
            let query = """
            query($owner: String!, $name: String!) {
              repository(owner: $owner, name: $name) {
                \(lookups.joined(separator: "\n    "))
              }
            }
            """
            let data: Data = try await graphQL(query, variables: ["owner": repository.owner, "name": repository.name])
            for case let object? in data.repository.values {
                guard let size = object.byteSize else { continue }
                result[object.oid] = Blob(oid: object.oid, byteSize: size, text: object.isBinary == true ? nil : object.text)
            }
        }
        return result
    }

    // MARK: Writing

    /// Creates `branch` pointing at `sha`.
    @discardableResult
    public func createBranch(_ branch: String, from sha: String) async throws -> String {
        struct Body: Encodable { let ref: String; let sha: String }
        struct Ref: Decodable {
            struct Object: Decodable { let sha: String }
            let object: Object
        }
        do {
            let (body, _) = try await rest("POST", repoPath("/git/refs"), json: Body(ref: "refs/heads/\(branch)", sha: sha))
            return try decode(Ref.self, body).object.sha
        } catch GitHubError.http(422, let message) where message.localizedCaseInsensitiveContains("already exists") {
            throw GitHubError.branchExists
        }
    }

    /// Commits file additions and deletions to a branch in one call.
    ///
    /// Fails with `.staleHead` when the branch no longer points at `expectedHeadOid`, so a sync never
    /// overwrites work pushed from another device. A rename is an addition plus a deletion.
    public func commit(
        to branch: String,
        expectedHeadOid: String,
        headline: String,
        body: String? = nil,
        additions: [FileAddition] = [],
        deletions: [String] = []
    ) async throws -> Commit {
        struct Data: Decodable {
            struct Payload: Decodable {
                struct C: Decodable { let oid: String; let url: URL }
                let commit: C
            }
            let createCommitOnBranch: Payload?
        }
        let mutation = """
        mutation($input: CreateCommitOnBranchInput!) {
          createCommitOnBranch(input: $input) { commit { oid url } }
        }
        """
        var message: [String: Any] = ["headline": headline]
        if let body { message["body"] = body }
        let input: [String: Any] = [
            "branch": ["repositoryNameWithOwner": repository.nameWithOwner, "branchName": branch],
            "expectedHeadOid": expectedHeadOid,
            "message": message,
            "fileChanges": [
                "additions": additions.map { ["path": $0.path, "contents": $0.contents.base64EncodedString()] },
                "deletions": deletions.map { ["path": $0] },
            ],
        ]
        do {
            let data: Data = try await graphQL(mutation, variables: ["input": input])
            guard let commit = data.createCommitOnBranch?.commit else {
                throw GitHubError.unexpectedResponse("createCommitOnBranch returned no commit")
            }
            return Commit(oid: commit.oid, url: commit.url)
        } catch GitHubError.graphQL(let messages) where messages.contains(where: { $0.contains("Expected branch to point to") }) {
            throw GitHubError.staleHead(message: messages.joined(separator: "\n"))
        }
    }

    /// Opens a pull request; drafts by default. Fails with `.pullRequestExists` when `head` already has an open one.
    public func openPullRequest(title: String, head: String, base: String = "main", body: String? = nil, draft: Bool = true) async throws -> PullRequest {
        struct Body: Encodable { let title: String; let head: String; let base: String; let body: String?; let draft: Bool }
        do {
            let (data, _) = try await rest("POST", repoPath("/pulls"), json: Body(title: title, head: head, base: base, body: body, draft: draft))
            return try decode(PullRequestResponse.self, data).pullRequest
        } catch GitHubError.http(422, let message) where message.localizedCaseInsensitiveContains("already exists") {
            throw GitHubError.pullRequestExists
        }
    }

    /// Renames a pull request, for when the post's title changes.
    public func updatePullRequest(number: Int, title: String) async throws -> PullRequest {
        struct Body: Encodable { let title: String }
        let (data, _) = try await rest("PATCH", repoPath("/pulls/\(number)"), json: Body(title: title))
        return try decode(PullRequestResponse.self, data).pullRequest
    }

    /// A pull request's description; nil when it has none.
    public func pullRequestBody(number: Int) async throws -> String? {
        struct Response: Decodable { let body: String? }
        let (data, _) = try await rest("GET", repoPath("/pulls/\(number)"))
        return try decode(Response.self, data).body
    }

    /// Replaces a pull request's description, such as to add `Closes #N` lines.
    public func updatePullRequestBody(number: Int, body: String) async throws {
        struct Body: Encodable { let body: String }
        _ = try await rest("PATCH", repoPath("/pulls/\(number)"), json: Body(body: body))
    }

    /// Closes a pull request without merging it.
    public func closePullRequest(number: Int) async throws -> PullRequest {
        struct Body: Encodable { let state = "closed" }
        let (data, _) = try await rest("PATCH", repoPath("/pulls/\(number)"), json: Body())
        return try decode(PullRequestResponse.self, data).pullRequest
    }

    /// Deletes a branch. Deleting one that's already gone is not an error.
    public func deleteBranch(_ branch: String) async throws {
        do {
            _ = try await rest("DELETE", repoPath("/git/refs/heads/\(Self.escapeRef(branch))"))
        } catch GitHubError.http(422, _) {
            // "Reference does not exist"
        } catch GitHubError.notFound {
        }
    }

    // MARK: Pull requests

    /// Open pull requests against `base`, newest first. One page of 100 is plenty for one person's site.
    public func openPullRequests(base: String = "main") async throws -> [PullRequest] {
        let (data, _) = try await rest("GET", repoPath("/pulls?state=open&base=\(base)&per_page=100"))
        return try decode([PullRequestResponse].self, data).map(\.pullRequest)
    }

    /// One pull request, including whether it was merged.
    public func pullRequest(number: Int) async throws -> PullRequest {
        let (data, _) = try await rest("GET", repoPath("/pulls/\(number)"))
        return try decode(PullRequestResponse.self, data).pullRequest
    }

    /// Paths a pull request adds or changes. Removed files are left out.
    public func pullRequestFiles(number: Int) async throws -> [String] {
        struct File: Decodable { let filename: String; let status: String }
        let (data, _) = try await rest("GET", repoPath("/pulls/\(number)/files?per_page=100"))
        return try decode([File].self, data).filter { $0.status != "removed" }.map(\.filename)
    }

    // MARK: Publishing

    /// Check runs on a commit, such as Validate Build and Validate Spelling.
    public func checkRuns(ref: String) async throws -> [CheckRun] {
        struct Output: Decodable { let annotations_count: Int? }
        struct Run: Decodable {
            let id: Int; let name: String; let status: String; let conclusion: String?
            let started_at: String?; let completed_at: String?; let html_url: URL?; let output: Output?
        }
        struct Page: Decodable { let check_runs: [Run] }
        let (data, _) = try await rest("GET", repoPath("/commits/\(Self.escapeRef(ref))/check-runs?per_page=100"))
        return try decode(Page.self, data).check_runs.map {
            CheckRun(id: $0.id, name: $0.name, outcome: RunOutcome(status: $0.status, conclusion: $0.conclusion),
                     startedAt: Self.date($0.started_at), completedAt: Self.date($0.completed_at), htmlURL: $0.html_url,
                     annotationCount: $0.output?.annotations_count ?? 0)
        }
    }

    /// A check run's line messages: cspell's unknown words, a build's errors.
    public func annotations(checkRunID: Int) async throws -> [CheckAnnotation] {
        struct A: Decodable {
            let path: String; let start_line: Int; let start_column: Int?; let annotation_level: String; let message: String
        }
        let (data, _) = try await rest("GET", repoPath("/check-runs/\(checkRunID)/annotations?per_page=100"))
        return try decode([A].self, data).map {
            CheckAnnotation(path: $0.path, line: $0.start_line, column: $0.start_column, level: $0.annotation_level, message: $0.message)
        }
    }

    /// Turns a draft PR into one ready for review.
    public func markReadyForReview(pullRequestID: String) async throws {
        struct Data: Decodable {}
        let mutation = """
        mutation($id: ID!) {
          markPullRequestReadyForReview(input: { pullRequestId: $id }) { pullRequest { isDraft } }
        }
        """
        let _: Data = try await graphQL(mutation, variables: ["id": pullRequestID])
    }

    /// Asks GitHub to squash-merge once the required checks pass. Fails with `.pullRequestIsClean`
    /// when it could merge right now; merge it directly then.
    public func enableAutoMerge(pullRequestID: String, commitHeadline: String) async throws {
        struct Data: Decodable {}
        let mutation = """
        mutation($id: ID!, $headline: String!) {
          enablePullRequestAutoMerge(input: { pullRequestId: $id, mergeMethod: SQUASH, commitHeadline: $headline }) {
            pullRequest { autoMergeRequest { enabledAt } }
          }
        }
        """
        do {
            let _: Data = try await graphQL(mutation, variables: ["id": pullRequestID, "headline": commitHeadline])
        } catch GitHubError.graphQL(let messages) where messages.contains(where: { $0.localizedCaseInsensitiveContains("clean status") }) {
            throw GitHubError.pullRequestIsClean
        }
    }

    public func disableAutoMerge(pullRequestID: String) async throws {
        struct Data: Decodable {}
        let mutation = """
        mutation($id: ID!) {
          disablePullRequestAutoMerge(input: { pullRequestId: $id }) { pullRequest { number } }
        }
        """
        let _: Data = try await graphQL(mutation, variables: ["id": pullRequestID])
    }

    /// Squash-merges with `commitTitle` as the commit on `main`, only if the head is still `sha`.
    /// Returns the merge commit's sha.
    public func mergePullRequest(number: Int, commitTitle: String, sha: String) async throws -> String {
        struct Body: Encodable { let merge_method = "squash"; let commit_title: String; let commit_message = ""; let sha: String }
        struct Result: Decodable { let sha: String }
        let (data, _) = try await rest("PUT", repoPath("/pulls/\(number)/merge"), json: Body(commit_title: commitTitle, sha: sha))
        return try decode(Result.self, data).sha
    }

    /// Runs of a workflow file (such as `jekyll_deploy.yml`) for one commit, newest first.
    public func workflowRuns(workflowFile: String, headSHA: String) async throws -> [WorkflowRun] {
        struct Run: Decodable {
            let id: Int; let head_sha: String; let status: String; let conclusion: String?
            let html_url: URL; let run_started_at: String?; let updated_at: String?; let display_title: String?
        }
        struct Page: Decodable { let workflow_runs: [Run] }
        let (data, _) = try await rest("GET", repoPath("/actions/workflows/\(workflowFile)/runs?head_sha=\(headSHA)&per_page=10"))
        return try decode(Page.self, data).workflow_runs.map {
            WorkflowRun(id: $0.id, headSHA: $0.head_sha, outcome: RunOutcome(status: $0.status, conclusion: $0.conclusion),
                        htmlURL: $0.html_url, startedAt: Self.date($0.run_started_at), updatedAt: Self.date($0.updated_at),
                        title: $0.display_title)
        }
    }

    /// How `head` relates to `base`, such as whether the commit the live site was built from
    /// includes a merge. `per_page=1` keeps GitHub from listing every commit between them.
    public func compare(base: String, head: String) async throws -> CommitComparison {
        struct Result: Decodable { let status: String }
        let (data, _) = try await rest("GET", repoPath("/compare/\(base)...\(head)?per_page=1"))
        return CommitComparison(rawValue: try decode(Result.self, data).status) ?? .diverged
    }

    // MARK: Activity

    /// The newest runs of a workflow file on any commit, such as the last few deploys.
    public func recentWorkflowRuns(workflowFile: String, count: Int = 10) async throws -> [WorkflowRun] {
        struct Run: Decodable {
            let id: Int; let head_sha: String; let status: String; let conclusion: String?
            let html_url: URL; let run_started_at: String?; let updated_at: String?; let display_title: String?
        }
        struct Page: Decodable { let workflow_runs: [Run] }
        let (data, _) = try await rest("GET", repoPath("/actions/workflows/\(workflowFile)/runs?per_page=\(count)"))
        return try decode(Page.self, data).workflow_runs.map {
            WorkflowRun(id: $0.id, headSHA: $0.head_sha, outcome: RunOutcome(status: $0.status, conclusion: $0.conclusion),
                        htmlURL: $0.html_url, startedAt: Self.date($0.run_started_at), updatedAt: Self.date($0.updated_at),
                        title: $0.display_title)
        }
    }

    /// Closed pull requests against `base`, most recently updated first. Merged ones have `mergedAt`.
    public func recentlyClosedPullRequests(base: String = "main", count: Int = 20) async throws -> [PullRequest] {
        let (data, _) = try await rest("GET", repoPath("/pulls?state=closed&base=\(base)&sort=updated&direction=desc&per_page=\(count)"))
        return try decode([PullRequestResponse].self, data).map(\.pullRequest)
    }

    /// Runs a workflow run's failed jobs again, such as a deploy that hit a flaky step.
    public func rerunFailedJobs(runID: Int) async throws {
        _ = try await rest("POST", repoPath("/actions/runs/\(runID)/rerun-failed-jobs"))
    }

    // MARK: Issues and workflows

    /// Issues with every one of `labels`, newest first. Pull requests, which the issues API also lists, are left out.
    public func issues(labels: [String], state: GitHubIssue.State = .open) async throws -> [GitHubIssue] {
        struct Label: Decodable { let name: String }
        struct Item: Decodable {
            let number: Int; let node_id: String; let title: String; let state: String; let html_url: URL
            let body: String?; let created_at: String; let updated_at: String?; let labels: [Label]?
            let pull_request: PullRequestMarker?
        }
        struct PullRequestMarker: Decodable {}
        let query = [
            "labels=\(labels.joined(separator: ",").addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? "")",
            "state=\(state.rawValue)", "sort=created", "direction=desc", "per_page=100",
        ].joined(separator: "&")
        let (data, _) = try await rest("GET", repoPath("/issues?\(query)"))
        return try decode([Item].self, data).filter { $0.pull_request == nil }.map {
            GitHubIssue(number: $0.number, nodeID: $0.node_id, title: $0.title, state: GitHubIssue.State(rawValue: $0.state) ?? .open,
                  htmlURL: $0.html_url, body: $0.body ?? "", createdAt: Self.date($0.created_at) ?? .distantPast,
                  updatedAt: Self.date($0.updated_at), labels: ($0.labels ?? []).map(\.name))
        }
    }

    /// Starts a `workflow_dispatch` run of a workflow file, such as `site_link_check.yaml`, on `ref`.
    /// GitHub answers 204 with no run id; the run shows up in the workflow's runs a few seconds later.
    public func dispatchWorkflow(_ workflowFile: String, ref: String = "main") async throws {
        struct Body: Encodable { let ref: String }
        _ = try await rest("POST", repoPath("/actions/workflows/\(Self.escapeRef(workflowFile))/dispatches"), json: Body(ref: ref))
    }

    static func date(_ string: String?) -> Date? {
        string.flatMap { try? Date($0, strategy: .iso8601) }
    }

    // MARK: Transport

    private func repoPath(_ suffix: String) -> String {
        "/repos/\(repository.owner)/\(repository.name)\(suffix)"
    }

    private func objectVariables(ref: String, path: String) -> [String: Any] {
        ["owner": repository.owner, "name": repository.name, "expression": "\(ref):\(path)"]
    }

    private func rest(_ method: String, _ path: String, json: (any Encodable)? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: apiURL.absoluteString + path)!)
        request.httpMethod = method
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let json {
            request.httpBody = try JSONEncoder().encode(json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await send(request)
    }

    private func graphQL<T: Decodable>(_ query: String, variables: [String: Any]) async throws -> T {
        var request = URLRequest(url: apiURL.appending(path: "graphql"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables], options: [.sortedKeys])
        let (body, _) = try await send(request)
        let envelope = try decode(GraphQLEnvelope<T>.self, body)
        if let errors = envelope.errors, !errors.isEmpty {
            // GraphQL reports its rate limit as a 200 with an error of this type.
            if errors.contains(where: { $0.type == "RATE_LIMITED" }) {
                let resetAt = rateLimit.map(\.resetAt).flatMap { $0 > now() ? $0 : nil } ?? now().addingTimeInterval(60)
                pausedUntil = resetAt
                throw GitHubError.rateLimited(resetAt: resetAt)
            }
            throw GitHubError.graphQL(messages: errors.map(\.message))
        }
        guard let data = envelope.data else { throw GitHubError.unexpectedResponse("GraphQL response had no data") }
        return data
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let pausedUntil, now() < pausedUntil { throw GitHubError.rateLimited(resetAt: pausedUntil) }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Masthead", forHTTPHeaderField: "User-Agent")
        // The ETags below do the caching; URLSession's own cache would hide the 304s.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let key = request.httpMethod == "GET" ? request.url?.absoluteString : nil
        let cached = key.flatMap { conditional[$0] }
        if let cached { request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }

        let (data, response) = try await transport.send(request)
        rateLimit = Self.parseRateLimit(response) ?? rateLimit

        switch response.statusCode {
        case 304 where cached != nil:
            return (cached!.body, response)
        case 200..<300:
            if let key {
                if let etag = response.value(forHTTPHeaderField: "ETag") {
                    if conditional.count >= Self.conditionalCapacity, conditional[key] == nil { conditional.removeAll() }
                    conditional[key] = (etag, data)
                } else {
                    conditional[key] = nil
                }
            }
            return (data, response)
        case 401:
            onUnauthorized?()
            throw GitHubError.unauthorized
        case 403, 429:
            // The primary limit sends remaining 0; secondary limits send Retry-After, or only say so in
            // the message, and GitHub asks for at least a minute's wait then.
            let retryAfter = response.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init)
            let message = Self.errorMessage(data)
            let isSecondary = message.localizedCaseInsensitiveContains("secondary rate limit")
            if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0" || response.statusCode == 429
                || retryAfter != nil || isSecondary {
                let resetAt = retryAfter.map { now().addingTimeInterval($0) }
                    ?? (isSecondary ? nil : rateLimit?.resetAt) ?? now().addingTimeInterval(60)
                pausedUntil = resetAt
                throw GitHubError.rateLimited(resetAt: resetAt)
            }
            throw GitHubError.forbidden(message: message)
        case 404:
            throw GitHubError.notFound
        default:
            throw GitHubError.http(status: response.statusCode, message: Self.errorMessage(data))
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw GitHubError.unexpectedResponse("\(T.self): \(error)")
        }
    }

    // MARK: Parsing helpers

    /// The top-level message plus any detail messages, as in a 422's `errors: [{message}]`.
    static func errorMessage(_ data: Data) -> String {
        struct Detail: Decodable { let message: String? }
        struct E: Decodable { let message: String; let errors: [Detail]? }
        guard let error = try? JSONDecoder().decode(E.self, from: data) else {
            return String(decoding: data.prefix(200), as: UTF8.self)
        }
        let details = (error.errors ?? []).compactMap(\.message)
        return ([error.message] + details).joined(separator: ": ")
    }

    static func parseRateLimit(_ response: HTTPURLResponse) -> RateLimit? {
        guard let limit = response.value(forHTTPHeaderField: "x-ratelimit-limit").flatMap(Int.init),
              let remaining = response.value(forHTTPHeaderField: "x-ratelimit-remaining").flatMap(Int.init),
              let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init)
        else { return nil }
        return RateLimit(limit: limit, remaining: remaining, resetAt: Date(timeIntervalSince1970: reset))
    }

    /// GitHub sends e.g. `2027-01-01 00:00:00 UTC` or `2027-01-01 00:00:00 -0600`.
    static func parseTokenExpiration(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss zzz", "yyyy-MM-dd HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    /// SHA-1 or SHA-256 hex, so an oid can be put into a query safely.
    static func isObjectID(_ value: String) -> Bool {
        (value.count == 40 || value.count == 64) && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// Branch names like `post/2026-06-22-Slug` keep their slashes in ref paths.
    static func escapeRef(_ ref: String) -> String {
        ref.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
    }
}

private struct GraphQLEnvelope<T: Decodable>: Decodable {
    struct Message: Decodable {
        let message: String
        /// `RATE_LIMITED`, `NOT_FOUND` and the like; not every error has one.
        let type: String?
    }
    let data: T?
    let errors: [Message]?
}

private struct PullRequestResponse: Decodable {
    struct Ref: Decodable { let ref: String; let sha: String }
    let number: Int
    let node_id: String
    let html_url: URL
    let title: String
    let state: String
    let draft: Bool?
    /// Lists leave out `merged`, but every shape has `merged_at`.
    let merged_at: String?
    let merge_commit_sha: String?
    let auto_merge: AutoMerge?
    let head: Ref
    let base: Ref

    struct AutoMerge: Decodable {}

    var pullRequest: PullRequest {
        let state: PullRequest.State = merged_at != nil ? .merged : (self.state == "open" ? .open : .closed)
        return PullRequest(number: number, nodeID: node_id, htmlURL: html_url, title: title, state: state,
                           isDraft: draft ?? false, headRef: head.ref, headSHA: head.sha, baseRef: base.ref,
                           // GitHub fills merge_commit_sha with a test merge while open; only a merged one is real.
                           mergeCommitSHA: state == .merged ? merge_commit_sha : nil, autoMergeEnabled: auto_merge != nil,
                           mergedAt: GitHubClient.date(merged_at))
    }
}
