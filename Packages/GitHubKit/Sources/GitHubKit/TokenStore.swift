import Foundation
import Security

/// Where the GitHub token lives.
public protocol TokenStore: Sendable {
    func load() throws -> String?
    func save(_ token: String) throws
    func delete() throws
}

public enum TokenStoreError: Error, Equatable {
    case keychain(OSStatus)
    /// The app isn't signed with a keychain entitlement (unsigned test runners hit this on macOS).
    case missingEntitlement
}

/// Keeps the token in the Keychain, synced through iCloud Keychain so it's entered once per account.
///
/// Uses the data-protection keychain on every platform, which on macOS requires the app to be signed
/// with a team (see `Masthead.entitlements`).
public struct KeychainTokenStore: TokenStore {
    public let service: String
    public let account: String
    public let synchronizable: Bool

    public init(service: String = "com.tomarra.masthead.github", account: String = "personal-access-token", synchronizable: Bool = true) {
        self.service = service
        self.account = account
        self.synchronizable = synchronizable
    }

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!,
        ]
    }

    public func load() throws -> String? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound:
            return nil
        default:
            throw Self.error(status)
        }
    }

    public func save(_ token: String) throws {
        let data = Data(token.utf8)
        let update: [CFString: Any] = [kSecValueData: data]
        var status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData] = data
            // Synced items can't be ThisDeviceOnly.
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecAttrLabel] = "Masthead GitHub token"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    public func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    private static func error(_ status: OSStatus) -> TokenStoreError {
        status == errSecMissingEntitlement ? .missingEntitlement : .keychain(status)
    }
}

/// In-memory store for previews and tests.
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    public init(token: String? = nil) {
        self.token = token
    }

    public func load() throws -> String? { lock.withLock { token } }
    public func save(_ token: String) throws { lock.withLock { self.token = token } }
    public func delete() throws { lock.withLock { token = nil } }
}

/// Checks the shape of a pasted token before any network call.
public enum TokenFormat {
    /// Fine-grained tokens start with `github_pat_`; classic ones with `ghp_`.
    public static func isFineGrained(_ token: String) -> Bool {
        token.hasPrefix("github_pat_") && token.count > 40
    }

    public static func trimmed(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
