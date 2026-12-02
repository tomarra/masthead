import Foundation
import Testing
@testable import GitHubKit

@Suite("Token storage")
struct TokenStoreTests {
    @Test("In-memory store saves, replaces and deletes")
    func inMemory() throws {
        let store = InMemoryTokenStore()
        #expect(try store.load() == nil)
        try store.save("github_pat_one")
        try store.save("github_pat_two")
        #expect(try store.load() == "github_pat_two")
        try store.delete()
        #expect(try store.load() == nil)
    }

    /// Runs against the real Keychain where the test runner is allowed to use it (the iOS simulator).
    /// Unsigned macOS test runners lack the keychain entitlement; the app target covers that case.
    @Test("Keychain store round-trips a token", arguments: [false, true])
    func keychain(synchronizable: Bool) throws {
        let store = KeychainTokenStore(service: "com.tomarra.masthead.tests.\(UUID().uuidString)", synchronizable: synchronizable)
        do {
            try store.save("github_pat_first")
        } catch TokenStoreError.missingEntitlement {
            return
        }
        defer { try? store.delete() }
        #expect(try store.load() == "github_pat_first")
        try store.save("github_pat_second")
        #expect(try store.load() == "github_pat_second")
        try store.delete()
        #expect(try store.load() == nil)
        try store.delete()  // deleting nothing is fine
    }

    @Test("Token format checks")
    func format() {
        #expect(TokenFormat.isFineGrained("github_pat_11AAAAAAA0123456789_abcdefghijklmnopqrstuvwxyz"))
        #expect(!TokenFormat.isFineGrained("ghp_abcdefghijklmnopqrstuvwxyz0123456789"))
        #expect(!TokenFormat.isFineGrained("github_pat_short"))
        #expect(TokenFormat.trimmed("  github_pat_x\n") == "github_pat_x")
    }
}
