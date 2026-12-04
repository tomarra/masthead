import Foundation
import GitHubKit
import Observation

/// Who is signed in, and with what token. The token lives only in the `TokenStore`.
@MainActor
@Observable
final class Session {
    enum State: Equatable {
        case checking
        case signedOut
        /// `access` is nil when the token is stored but GitHub couldn't be reached to verify it.
        case signedIn(access: RepositoryAccess?)
    }

    private(set) var state: State = .checking
    private(set) var isWorking = false
    /// A message for the sign-in screen, or a banner when signed in.
    private(set) var problem: String?

    private let store: any TokenStore
    /// A client for a token; the closure is called if GitHub refuses that token.
    private let makeClient: @Sendable (_ token: String, _ onUnauthorized: @escaping @Sendable () -> Void) -> GitHubClient
    private let now: @Sendable () -> Date

    /// Warn this long before the token expires (fine-grained tokens last at most a year).
    static let expiryWarningWindow: TimeInterval = 14 * 24 * 60 * 60

    init(
        store: any TokenStore,
        makeClient: @escaping @Sendable (String, @escaping @Sendable () -> Void) -> GitHubClient = {
            GitHubClient(token: $0, onUnauthorized: $1)
        },
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.store = store
        self.makeClient = makeClient
        self.now = now
    }

    /// A client for the signed-in token, for the rest of the app. If GitHub refuses the token later
    /// (revoked or expired while the app runs), the app goes back to sign-in.
    func client() -> GitHubClient? {
        guard case .signedIn = state, let token = try? store.load() else { return nil }
        return makeClient(token) { [weak self] in
            Task { @MainActor in self?.tokenRefused(token) }
        }
    }

    /// GitHub answered 401 to `token`. If it's still the signed-in one, forget it and ask for a new one;
    /// a client of an older token finishing late changes nothing.
    func tokenRefused(_ token: String) {
        guard case .signedIn = state, (try? store.load()) == token else { return }
        try? store.delete()
        problem = "GitHub stopped accepting your token. It may have expired or been revoked. Paste a new one; your drafts are kept on this device."
        state = .signedOut
    }

    /// On launch: pick up a token saved on this or another device (iCloud Keychain) and check it still works.
    func restore() async {
        let token: String?
        do {
            token = try store.load()
        } catch {
            problem = Self.describe(error)
            state = .signedOut
            return
        }
        guard let token else {
            state = .signedOut
            return
        }
        do {
            state = .signedIn(access: try await verify(token))
            problem = nil
        } catch GitHubError.unauthorized {
            try? store.delete()
            problem = "Your GitHub token stopped working. It may have expired or been revoked. Paste a new one."
            state = .signedOut
        } catch let error as SignInError {
            problem = error.message
            state = .signedOut
        } catch {
            // Offline or GitHub is down: stay signed in and try again later.
            state = .signedIn(access: nil)
            problem = "Couldn't reach GitHub to check your token."
        }
    }

    /// Checks a pasted token against the site repo and saves it only if it can push.
    func signIn(token input: String) async {
        let token = TokenFormat.trimmed(input)
        guard !token.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let access = try await verify(token)
            try store.save(token)
            problem = nil
            state = .signedIn(access: access)
        } catch {
            problem = Self.describe(error)
        }
    }

    func signOut() {
        do {
            try store.delete()
            problem = nil
        } catch {
            problem = Self.describe(error)
        }
        state = .signedOut
    }

    /// "Your token expires in 9 days" when within the warning window.
    var expiryWarning: String? {
        guard case .signedIn(let access?) = state, let expiry = access.tokenExpiresAt else { return nil }
        let remaining = expiry.timeIntervalSince(now())
        guard remaining < Self.expiryWarningWindow else { return nil }
        if remaining <= 0 { return "Your GitHub token has expired." }
        let days = Int((remaining / 86_400).rounded(.up))
        return days == 1 ? "Your GitHub token expires tomorrow." : "Your GitHub token expires in \(days) days."
    }

    // MARK: Private

    private struct SignInError: Error {
        let message: String
    }

    private func verify(_ token: String) async throws -> RepositoryAccess {
        // A refusal here is the thrown error, which the callers handle.
        let access = try await makeClient(token, {}).repositoryAccess()
        guard access.canPush else {
            throw SignInError(message: "This token can read \(access.nameWithOwner) but can't write to it. Give it Contents and Pull requests write access.")
        }
        return access
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as SignInError:
            error.message
        case GitHubError.unauthorized:
            "GitHub didn't accept that token. Check it was copied in full and hasn't expired."
        case GitHubError.notFound:
            "This token can't see \(Repository.site.nameWithOwner). Make sure the token's repository access includes it."
        case GitHubError.forbidden(let message):
            "GitHub refused: \(message)"
        case GitHubError.rateLimited:
            "GitHub's rate limit was hit. Try again in a few minutes."
        case TokenStoreError.missingEntitlement:
            "The Keychain isn't available to this build. Set a development team in the project to sign the app."
        case TokenStoreError.keychain(let status):
            "Couldn't save to the Keychain (error \(status))."
        case let error as URLError:
            "Couldn't reach GitHub: \(error.localizedDescription)"
        default:
            "Something went wrong: \(error.localizedDescription)"
        }
    }
}
