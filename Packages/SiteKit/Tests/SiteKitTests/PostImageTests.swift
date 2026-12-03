import Testing
@testable import SiteKit

@Suite("Post images")
struct PostImageTests {
    @Test("Image markdown in the site's style, with the caption on the next line")
    func markdown() {
        #expect(PostImage.markdown(filename: "Bike.webp", alt: "On the bike") ==
            "![On the bike]({{site.baseurl}}/images/posts/Bike.webp)")
        #expect(PostImage.markdown(filename: "Bike.webp", alt: "On the bike", caption: " Mile 30 ") ==
            "![On the bike]({{site.baseurl}}/images/posts/Bike.webp)\n_Mile 30_")
        #expect(PostImage.markdown(filename: "a.webp", alt: "a [b]\nc", caption: "  ") ==
            "![a (b) c]({{site.baseurl}}/images/posts/a.webp)")
    }

    @Test("Referenced images: the hero first, then markdown and HTML references, once each")
    func referenced() throws {
        let post = try Post(parsing: """
        ---
        layout: post
        title: Race
        image: Hero.webp
        ---

        ![Swim]({{site.baseurl}}/images/posts/Swim.webp)
        _Caption_

        <div class="image-pair">
        <figure><img src="{{site.baseurl}}/images/posts/Bike_1.webp" alt="" /></figure>
        <figure><img src='/images/posts/Run-2.webp?v=1' alt="" /></figure>
        </div>

        ![Again]({{site.baseurl}}/images/posts/Swim.webp) and ![Hero](/images/posts/Hero.webp)

        """)
        #expect(PostImage.referencedFilenames(in: post) == ["Hero.webp", "Swim.webp", "Bike_1.webp", "Run-2.webp"])
    }

    @Test("New filenames are cleaned and never reuse a taken name, ignoring case")
    func filenames() {
        #expect(PostImage.filename(stem: "2026 Happy Valley!", taken: []) == "2026-Happy-Valley.webp")
        #expect(PostImage.filename(stem: "IMG_1234", taken: ["img_1234.webp"]) == "IMG_1234-2.webp")
        #expect(PostImage.filename(stem: "x", taken: ["x.webp", "x-2.webp"]) == "x-3.webp")
        #expect(PostImage.filename(stem: "///", taken: []) == "image.webp")
        #expect(PostImage.filename(stem: "Café", taken: []) == "Caf.webp")
    }
}
