import Testing
@testable import SiteKit

struct SiteConfigurationTests {
    @Test func changesOnlyTheValue() throws {
        let original = "# Header\ntitle: Old # keep this\nhero:\n  hero__title: I'm Tom # greeting\npaginate: 10\nunknown: untouched\n"
        var config = try SiteConfiguration(text: original)
        try config.set("New # title", for: "title")
        #expect(config.text == original.replacingOccurrences(of: "title: Old", with: "title: \"New # title\""))
        try config.set("Hello", for: "hero.hero__title")
        #expect(config.text.contains("  hero__title: \"Hello\" # greeting"))
        try config.set("20", for: "paginate")
        #expect(config.text.contains("paginate: 20\nunknown: untouched"))
    }
    @Test func refusesUnsupportedScalarWithoutDamage() throws {
        let original = "title: |\n  Multiline\n  title\n"
        var config = try SiteConfiguration(text: original)
        #expect(throws: (any Error).self) { try config.set("Replacement", for: "title") }
        #expect(config.text == original)
    }
    @Test func socialReorderAndEmptyList() throws {
        let original = "# keep\nsocial:\n  - { icon: one, label: One, link: 'https://one.test' }\n  - { icon: two, label: Two, link: 'https://two.test' }\n\n# Hero\nhero: {}\n"
        var config = try SiteConfiguration(text: original)
        var links = try config.socialLinks()
        try config.setSocialLinks(links)
        #expect(config.text == original)
        links.swapAt(0, 1)
        try config.setSocialLinks(links)
        #expect(try config.socialLinks().first?.label == "Two")
        #expect(config.text.hasSuffix("\n# Hero\nhero: {}\n"))
        try config.setSocialLinks([])
        #expect(try config.socialLinks().isEmpty)
        try config.setSocialLinks(links)
        #expect(try config.socialLinks().count == 2)
    }
    @Test func socialLinkWithFragmentStaysEditable() throws {
        let original = "social:\n  - { icon: \"a\", label: \"About\", link: \"https://tomarra.com/#about\" }\n"
        var config = try SiteConfiguration(text: original)
        var links = try config.socialLinks()
        links.append(.init(icon: "b", label: "B", link: "https://b.test"))
        try config.setSocialLinks(links)
        #expect(try config.socialLinks().map(\.link) == ["https://tomarra.com/#about", "https://b.test"])
        #expect(SiteConfiguration.hasComment("  - { link: 'x' } # note"))
        #expect(SiteConfiguration.hasComment("# whole line"))
        #expect(!SiteConfiguration.hasComment("  - { link: \"https://x.test/ #y\" }"))
    }
}
