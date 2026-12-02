import Foundation
import GitHubKit
import Testing

/// The real Keychain, from inside the signed app. Needs a development team on macOS and devices;
/// without one the store reports `missingEntitlement`, which the sign-in screen explains.
@Suite("Keychain (app-hosted)")
struct KeychainTests {
    @Test("Token round-trips through the Keychain, synced and local", arguments: [true, false])
    func roundTrip(synchronizable: Bool) throws {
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
    }
}
