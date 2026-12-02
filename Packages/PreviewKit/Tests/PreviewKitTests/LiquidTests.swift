import Testing
@testable import PreviewKit

@Suite("Liquid")
struct LiquidTests {
    @Test("site.baseurl resolves to the site root")
    func baseURL() {
        #expect(Liquid.resolveBaseURL(in: "![a]({{site.baseurl}}/images/posts/x.webp) {{ site.baseurl }}/y")
            == "![a](/images/posts/x.webp) /y")
        #expect(Liquid.resolveBaseURL(in: "{{ page.title }}") == "{{ page.title }}")
    }
}
