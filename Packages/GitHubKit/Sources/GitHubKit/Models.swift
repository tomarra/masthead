import Foundation

public struct Repository: Hashable, Sendable {
    public let owner: String
    public let name: String

    public init(owner: String, name: String) {
        self.owner = owner
        self.name = name
    }

    public var nameWithOwner: String { "\(owner)/\(name)" }

    public static let site = Repository(owner: "tomarra", name: "tomarra.github.io")
}

public enum GitHubError: Error, Equatable, Sendable {
    /// The token is missing, wrong, expired or revoked (HTTP 401).
    case unauthorized
    /// The token works but can't do this (HTTP 403 without rate limiting).
    case forbidden(message: String)
    /// Out of requests until `resetAt`.
    case rateLimited(resetAt: Date?)
    case notFound
    /// The branch moved since `expectedHeadOid` was read: another device or the web pushed to it.
    case staleHead(message: String)
    /// `POST /git/refs` for a branch that already exists.
    case branchExists
    /// `POST /pulls` for a branch that already has an open pull request.
    case pullRequestExists
    /// Auto-merge can't be turned on because the pull request can merge right now.
    case pullRequestIsClean
    case http(status: Int, message: String)
    case graphQL(messages: [String])
    case unexpectedResponse(String)
}

public struct TreeEntry: Hashable, Sendable, Decodable {
    public let name: String
    public let path: String
    /// `blob` or `tree`.
    public let type: String
    public let oid: String

    public init(name: String, path: String, type: String, oid: String) {
        self.name = name
        self.path = path
        self.type = type
        self.oid = oid
    }
}

public struct Tree: Hashable, Sendable {
    /// Unchanged oid means unchanged contents, so callers can skip re-indexing.
    public let oid: String
    public let entries: [TreeEntry]

    public init(oid: String, entries: [TreeEntry]) {
        self.oid = oid
        self.entries = entries
    }
}

public struct Blob: Hashable, Sendable {
    public let oid: String
    public let byteSize: Int
    /// Nil for binary files; fetch those through REST contents.
    public let text: String?

    public init(oid: String, byteSize: Int, text: String?) {
        self.oid = oid
        self.byteSize = byteSize
        self.text = text
    }
}

public struct Commit: Hashable, Sendable {
    public let oid: String
    public let url: URL

    public init(oid: String, url: URL) {
        self.oid = oid
        self.url = url
    }
}

/// One file in a `createCommitOnBranch` call.
public struct FileAddition: Hashable, Sendable {
    public let path: String
    public let contents: Data

    public init(path: String, contents: Data) {
        self.path = path
        self.contents = contents
    }

    public init(path: String, text: String) {
        self.init(path: path, contents: Data(text.utf8))
    }
}

public struct PullRequest: Hashable, Sendable {
    public enum State: String, Hashable, Sendable, Codable {
        case open, closed, merged
    }

    public let number: Int
    /// GraphQL id, needed for `markPullRequestReadyForReview` and auto-merge.
    public let nodeID: String
    public let htmlURL: URL
    public let title: String
    public let state: State
    public let isDraft: Bool
    public let headRef: String
    public let headSHA: String
    public let baseRef: String
    /// The squash commit on `main`, once merged.
    public let mergeCommitSHA: String?
    /// GitHub will merge it once the required checks pass.
    public let autoMergeEnabled: Bool
    /// When it was merged, for Activity's recent merges.
    public let mergedAt: Date?

    public init(number: Int, nodeID: String, htmlURL: URL, title: String, state: State = .open, isDraft: Bool,
                headRef: String, headSHA: String, baseRef: String, mergeCommitSHA: String? = nil, autoMergeEnabled: Bool = false,
                mergedAt: Date? = nil) {
        self.number = number
        self.nodeID = nodeID
        self.htmlURL = htmlURL
        self.title = title
        self.state = state
        self.isDraft = isDraft
        self.headRef = headRef
        self.headSHA = headSHA
        self.baseRef = baseRef
        self.mergeCommitSHA = mergeCommitSHA
        self.autoMergeEnabled = autoMergeEnabled
        self.mergedAt = mergedAt
    }
}

/// How a check or workflow run turned out, folded from GitHub's status and conclusion.
public enum RunOutcome: String, Hashable, Sendable, Codable {
    case pending, success, failure, neutral

    init(status: String, conclusion: String?) {
        guard status == "completed" else {
            self = .pending
            return
        }
        switch conclusion {
        case "success": self = .success
        case "neutral", "skipped": self = .neutral
        default: self = .failure  // failure, cancelled, timed_out, action_required, stale
        }
    }
}

/// One check run on a commit, such as "Validate Spelling".
public struct CheckRun: Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let outcome: RunOutcome
    public let startedAt: Date?
    public let completedAt: Date?
    public let htmlURL: URL?
    public let annotationCount: Int

    public init(id: Int, name: String, outcome: RunOutcome, startedAt: Date? = nil, completedAt: Date? = nil,
                htmlURL: URL? = nil, annotationCount: Int = 0) {
        self.id = id
        self.name = name
        self.outcome = outcome
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.htmlURL = htmlURL
        self.annotationCount = annotationCount
    }
}

/// A line-level message on a check run: cspell's unknown words, or a build error.
public struct CheckAnnotation: Hashable, Sendable {
    public let path: String
    public let line: Int
    public let column: Int?
    /// `notice`, `warning` or `failure`.
    public let level: String
    public let message: String

    public init(path: String, line: Int, column: Int? = nil, level: String, message: String) {
        self.path = path
        self.line = line
        self.column = column
        self.level = level
        self.message = message
    }
}

/// One run of a workflow, such as "Deploy Jekyll site to Pages".
/// How one commit relates to another, from `GET /compare/{base}...{head}`.
public enum CommitComparison: String, Hashable, Sendable {
    case identical, ahead, behind, diverged

    /// `head` has every change `base` has: the same commit, or later on the same line.
    public var headIncludesBase: Bool { self == .identical || self == .ahead }
}

public struct WorkflowRun: Hashable, Sendable, Identifiable {
    public let id: Int
    public let headSHA: String
    public let outcome: RunOutcome
    public let htmlURL: URL
    public let startedAt: Date?
    public let updatedAt: Date?
    /// The commit's headline, as GitHub's run list shows it.
    public let title: String?

    public init(id: Int, headSHA: String, outcome: RunOutcome, htmlURL: URL, startedAt: Date? = nil, updatedAt: Date? = nil,
                title: String? = nil) {
        self.id = id
        self.title = title
        self.headSHA = headSHA
        self.outcome = outcome
        self.htmlURL = htmlURL
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }
}

/// An issue, such as the link checker's weekly "Link Checker Report".
public struct GitHubIssue: Hashable, Sendable, Identifiable, Codable {
    public enum State: String, Hashable, Sendable, Codable {
        case open, closed, all
    }

    public let number: Int
    public let nodeID: String
    public let title: String
    public let state: State
    public let htmlURL: URL
    public let body: String
    public let createdAt: Date
    public let updatedAt: Date?
    public let labels: [String]

    public var id: Int { number }

    public init(number: Int, nodeID: String = "", title: String, state: State = .open, htmlURL: URL, body: String,
                createdAt: Date, updatedAt: Date? = nil, labels: [String] = []) {
        self.number = number
        self.nodeID = nodeID
        self.title = title
        self.state = state
        self.htmlURL = htmlURL
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.labels = labels
    }
}

extension CharacterSet {
    /// A query value: unreserved characters only, so `,` `&` `=` and spaces are encoded.
    static let urlQueryValueAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~,"))
}

/// What the signed-in token can do on the site repo.
public struct RepositoryAccess: Hashable, Sendable {
    public let nameWithOwner: String
    public let defaultBranch: String
    public let canPush: Bool
    /// From the `github-authentication-token-expiration` header; nil for tokens that never expire.
    public let tokenExpiresAt: Date?
}

public struct RateLimit: Hashable, Sendable {
    public let limit: Int
    public let remaining: Int
    public let resetAt: Date
}
