import Foundation
import GitHubKit
import Testing
@testable import Masthead

/// Answers `GET /repos/tomarra/tomarra.github.io` with a fixed status and body.
struct StubTransport: HTTPTransport {
    var status = 200
    var push = true
    var expiry: String? = "2027-12-01 18:00:00 UTC"
    var offline = false

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if offline { throw URLError(.notConnectedToInternet) }
        let body = status == 200
            ? #"{"full_name":"tomarra/tomarra.github.io","default_branch":"main","permissions":{"push":\#(push)}}"#
            : #"{"message":"Bad credentials"}"#
        var headers: [String: String] = [:]
        headers["github-authentication-token-expiration"] = expiry
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}

@MainActor
@Suite("Session")
struct SessionTests {
    static let token = "github_pat_11AAAAAAA0123456789_abcdefghijklmnopqrstuvwxyz"

    func session(_ transport: StubTransport, store: InMemoryTokenStore = InMemoryTokenStore(), now: Date = .now) -> Session {
        Session(store: store, makeClient: { GitHubClient(token: $0, transport: transport, onUnauthorized: $1) }, now: { now })
    }

    @Test("A good token is verified, saved and signs in")
    func signIn() async throws {
        let store = InMemoryTokenStore()
        let session = session(StubTransport(), store: store)
        await session.signIn(token: "  \(Self.token)\n")
        guard case .signedIn(let access?) = session.state else { Issue.record("not signed in: \(session.state)"); return }
        #expect(access.canPush)
        #expect(try store.load() == Self.token, "saved trimmed")
        #expect(session.problem == nil)
    }

    @Test("A rejected token is not saved")
    func badToken() async throws {
        let store = InMemoryTokenStore()
        let session = session(StubTransport(status: 401), store: store)
        await session.restore()
        await session.signIn(token: Self.token)
        #expect(session.state == .signedOut)
        #expect(try store.load() == nil)
        #expect(session.problem?.contains("didn't accept") == true)
    }

    @Test("A read-only token is not saved")
    func readOnly() async throws {
        let store = InMemoryTokenStore()
        let session = session(StubTransport(push: false), store: store)
        await session.signIn(token: Self.token)
        #expect(try store.load() == nil)
        #expect(session.problem?.contains("can't write") == true)
    }

    @Test("Launch with no token shows sign-in")
    func restoreEmpty() async {
        let session = session(StubTransport())
        await session.restore()
        #expect(session.state == .signedOut)
    }

    @Test("Launch with a saved token signs in")
    func restoreSaved() async {
        let session = session(StubTransport(), store: InMemoryTokenStore(token: Self.token))
        await session.restore()
        guard case .signedIn(_?) = session.state else { Issue.record("\(session.state)"); return }
    }

    @Test("Launch with a revoked token forgets it")
    func restoreRevoked() async throws {
        let store = InMemoryTokenStore(token: Self.token)
        let session = session(StubTransport(status: 401), store: store)
        await session.restore()
        #expect(session.state == .signedOut)
        #expect(try store.load() == nil)
        #expect(session.problem != nil)
    }

    @Test("A token refused while signed in goes back to sign-in; an older token's refusal doesn't")
    func refusedWhileSignedIn() async throws {
        let store = InMemoryTokenStore(token: Self.token)
        let transport = SwitchableTransport()
        let session = Session(store: store, makeClient: { GitHubClient(token: $0, transport: transport, onUnauthorized: $1) })
        await session.restore()
        guard case .signedIn = session.state else { Issue.record("\(session.state)"); return }

        session.tokenRefused("github_pat_an_older_token")
        guard case .signedIn = session.state else { Issue.record("an older token signed out: \(session.state)"); return }

        let client = try #require(session.client())
        transport.set(status: 401)
        await #expect(throws: GitHubError.self) { _ = try await client.branchHead("main") }
        for _ in 0..<100 where session.state != .signedOut { await Task.yield() }
        #expect(session.state == .signedOut)
        #expect(try store.load() == nil)
        #expect(session.problem?.contains("stopped accepting") == true)
    }

    @Test("Launch offline stays signed in")
    func restoreOffline() async throws {
        let store = InMemoryTokenStore(token: Self.token)
        let session = session(StubTransport(offline: true), store: store)
        await session.restore()
        #expect(session.state == .signedIn(access: nil))
        #expect(try store.load() == Self.token)
    }

    @Test("Sign out deletes the token")
    func signOut() async throws {
        let store = InMemoryTokenStore(token: Self.token)
        let session = session(StubTransport(), store: store)
        await session.restore()
        session.signOut()
        #expect(session.state == .signedOut)
        #expect(try store.load() == nil)
    }

    @Test("Expiry warns inside 14 days", arguments: [
        (30.0, nil),
        (13.5, "Your GitHub token expires in 14 days."),
        (9.0, "Your GitHub token expires in 9 days."),
        (0.5, "Your GitHub token expires tomorrow."),
        (-1.0, "Your GitHub token has expired."),
    ] as [(Double, String?)])
    func expiryWarning(daysLeft: Double, message: String?) async {
        let expiry = Date(timeIntervalSince1970: 1_827_684_000)  // 2027-12-01 18:00 UTC
        let session = session(StubTransport(), store: InMemoryTokenStore(token: Self.token), now: expiry.addingTimeInterval(-daysLeft * 86_400))
        await session.restore()
        #expect(session.expiryWarning == message)
    }

    @Test("The new-token link asks for the right permissions")
    func newTokenURL() throws {
        let items = try #require(URLComponents(url: SignInView.newTokenURL, resolvingAgainstBaseURL: false)?.queryItems)
        let dict = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(dict["contents"] == "write")
        #expect(dict["pull_requests"] == "write")
        #expect(dict["workflows"] == nil)
        #expect(dict["target_name"] == "tomarra")
    }
}

/// `StubTransport` whose status can change partway through a test.
final class SwitchableTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var status = 200

    func set(status: Int) { lock.withLock { self.status = status } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await StubTransport(status: lock.withLock { status }).send(request)
    }
}
