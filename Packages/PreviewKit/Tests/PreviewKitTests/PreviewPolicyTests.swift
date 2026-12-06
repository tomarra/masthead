import Foundation
import Testing
@testable import PreviewKit

@Suite("What the preview may navigate to")
struct PreviewPolicyTests {
    static let base = URL(string: "https://tomarra.com/")!

    func policy(_ url: String, click: Bool = false, mainFrame: Bool = true) -> PreviewCoordinator.Decision {
        PreviewCoordinator.policy(for: URL(string: url)!, isLinkClick: click, isMainFrame: mainFrame, page: Self.base, base: Self.base)
    }

    @Test("Its own page loads; footnotes jump in place")
    func ownPage() {
        #expect(policy("https://tomarra.com/") == .allow)
        #expect(policy("about:blank") == .allow)
        #expect(policy("https://tomarra.com/#fn:1", click: true) == .allow)
    }

    @Test("Web and mail links open outside; other schemes don't open at all")
    func links() {
        #expect(policy("https://apple.com/", click: true) == .openOutside)
        #expect(policy("https://tomarra.com/tags/", click: true) == .openOutside)
        #expect(policy("mailto:a@b.test", click: true) == .openOutside)
        #expect(policy("file:///etc/hosts", click: true) == .block)
        #expect(policy("javascript:alert(1)", click: true) == .block)
    }

    @Test("A redirect or script can't take the page elsewhere; embeds in frames still load")
    func otherNavigation() {
        #expect(policy("https://evil.test/") == .block)
        #expect(policy("https://www.youtube.com/embed/x", mainFrame: false) == .allow)
    }
}
