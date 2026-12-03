import Testing
@testable import PreviewKit

@Suite("A draft's images preview from the device")
struct LocalImagesTests {
    @Test("Only the named images point at the local scheme")
    func rewrite() {
        let html = #"<img src="/images/posts/New.webp" alt="" /><img src='/images/posts/New.webp' /><img src="/images/posts/Old.webp" /><img src="/images/posts/New.webp.bak" />"#
        let out = LocalImages.rewrite(html, filenames: ["New.webp"])
        #expect(out == #"<img src="masthead-image://local/New.webp" alt="" /><img src='masthead-image://local/New.webp' /><img src="/images/posts/Old.webp" /><img src="/images/posts/New.webp.bak" />"#)
    }
}
