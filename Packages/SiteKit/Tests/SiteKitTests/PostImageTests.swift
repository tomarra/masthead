import Foundation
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

    @Test("Alt text can't escape its bracket, and a caption's underscores can't end it early")
    func escaping() {
        #expect(PostImage.markdown(filename: "a.webp", alt: "Path C:\\", caption: "snake_case names")
                == "![Path C:]({{site.baseurl}}/images/posts/a.webp)\n_snake\\_case names_")
    }

    @Test("An image pair matches the markup in the Chicago Marathon post, byte for byte")
    func pair() throws {
        let fixtures = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/_posts/2025-10-22-Chicago-Marathon-Race-Report.md")
        let post = try String(contentsOf: fixtures, encoding: .utf8)
        let markup = PostImage.pairMarkdown([
            .init(filename: "2025_Chicago_Marathon_Kim.webp", alt: "Kim before the race", caption: "Kim, running her 10th Chicago Marathon"),
            .init(filename: "2025_Chicago_Marathon_Mindi.webp", alt: "Mindi before the race", caption: "Mindi, ready to run Chicago"),
        ])
        #expect(post.contains(markup + "\n"))
        // No caption, no <em>; quotes and angle brackets escaped.
        #expect(PostImage.pairMarkdown([.init(filename: "a.webp", alt: "A \"big\" <day>", caption: " ")]) == """
        <div class="image-pair">
          <figure>
            <img class="image-pair-img" src="{{site.baseurl}}/images/posts/a.webp" alt="A &quot;big&quot; &lt;day&gt;">
          </figure>
        </div>
        """)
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

    @Test("Images with blank alt text are found, in markdown and image pairs; code is skipped")
    func missingAlt() {
        let body = """

        ![]({{site.baseurl}}/images/posts/Bike.webp)
        ![On the run]({{site.baseurl}}/images/posts/Run.webp)
        ![  ](https://example.com/remote.png)
        <div class="image-pair">
          <figure>
            <img class="image-pair-img" src="{{site.baseurl}}/images/posts/Left.webp" alt="">
          </figure>
          <figure>
            <img class="image-pair-img" src="{{site.baseurl}}/images/posts/Right.webp" alt="The finish">
          </figure>
          <img src="{{site.baseurl}}/images/posts/NoAlt.webp">
        </div>
        Inline `![](images/posts/Code.webp)` is code.
        ```
        ![](images/posts/Fenced.webp)
        ```

        """
        #expect(PostImage.missingAlt(in: body) == ["Bike.webp", "https://example.com/remote.png", "Left.webp", "NoAlt.webp"])
        #expect(PostImage.missingAlt(in: PostImage.markdown(filename: "a.webp", alt: "A") + "\n" +
            PostImage.pairMarkdown([.init(filename: "b.webp", alt: "B"), .init(filename: "c.webp", alt: "C")])).isEmpty)
    }

    @Test("Every published post has alt text on every image")
    func publishedPostsHaveAlt() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/_posts")
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "md" {
            let post = try Post(parsing: String(contentsOf: file, encoding: .utf8))
            #expect(PostImage.missingAlt(in: post.body).isEmpty, "\(file.lastPathComponent)")
        }
    }

    @Test("Suggested names follow the site's <year>_<Topic>_<Words> style")
    func suggestedStem() {
        #expect(PostImage.suggestedStem(year: 2026, slug: "2026-Happy-Valley-70.3", alt: "The swim") == "2026_Happy_Valley_Swim")
        #expect(PostImage.suggestedStem(year: 2026, slug: "2026-Happy-Valley-70.3", alt: "Climbing on the bike") == "2026_Happy_Valley_Climbing_Bike")
        #expect(PostImage.suggestedStem(year: 2025, slug: "Chicago-Marathon-Race-Report", alt: "Kim before the race") == "2025_Chicago_Marathon_Kim_Race")
        #expect(PostImage.suggestedStem(year: 2026, slug: "Notes", alt: "") == "2026_Notes")
        // Whatever it suggests is a valid file name.
        #expect(PostImage.filename(stem: PostImage.suggestedStem(year: 2026, slug: "Café-Day", alt: "Lattes & “art”"), taken: [])
            == "2026_Cafe_Day_Lattes_Art.webp")
    }
}
