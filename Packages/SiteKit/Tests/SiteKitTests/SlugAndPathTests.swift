import Foundation
import Testing
@testable import SiteKit

@Suite("Slugs, filenames and permalinks")
struct SlugAndPathTests {
    @Test("Slugs from titles", arguments: [
        ("2026 Happy Valley 70.3 Race Recap", "2026-Happy-Valley-70.3-Race-Recap"),
        ("Let's Try This Again", "Lets-Try-This-Again"),
        ("GitHub for Mac", "GitHub-for-Mac"),
        ("Rework - Book Review", "Rework-Book-Review"),
        ("Inverted Scrolling?!? My laptop is not an iPad!", "Inverted-Scrolling-My-laptop-is-not-an-iPad"),
        ("Flashlight for S40 1.0.0", "Flashlight-for-S40-1.0.0"),
        ("Café — Crème brûlée", "Cafe-Creme-brulee"),
        ("Straße Æsir Ørsted Łódź", "Strasse-AEsir-Orsted-Lodz"),
        ("Version 2. Done.", "Version-2-Done"),
        ("  spaced   out  ", "spaced-out"),
    ])
    func slugs(title: String, slug: String) {
        #expect(Slug.make(from: title) == slug)
        #expect(Slug.isValid(slug))
    }

    @Test("Note slugs use the first five words")
    func noteSlug() {
        #expect(Slug.make(fromNoteText: "Just finished a 5k swim in the lake this morning") == "Just-finished-a-5k-swim")
    }

    @Test("Note slugs fall back to the time in Chicago")
    func timeSlug() {
        // 19:32 UTC on June 22 is 14:32 in Chicago (CDT).
        let date = Date(timeIntervalSince1970: 1_782_156_720)
        #expect(Slug.make(fromTime: date) == "1432")
    }

    @Test("Invalid slugs", arguments: ["", "-a", "a-", "a--b", "a b", "a/b", "über"])
    func invalid(_ slug: String) {
        #expect(!Slug.isValid(slug))
    }

    @Test("Paths and permalinks")
    func paths() throws {
        let path = PostPath(date: PostDate(year: 2026, month: 6, day: 22), slug: "2026-Happy-Valley-70.3")
        #expect(path.filename == "2026-06-22-2026-Happy-Valley-70.3.md")
        #expect(path.repoPath == "_posts/2026-06-22-2026-Happy-Valley-70.3.md")
        #expect(path.permalink == "/2026/06/22/2026-Happy-Valley-70.3.html")
        #expect(path.url().absoluteString == "https://tomarra.com/2026/06/22/2026-Happy-Valley-70.3.html")
        #expect(path.newPostBranch == "post/2026-06-22-2026-Happy-Valley-70.3")
        #expect(PostPath(path: path.repoPath) == path)
    }

    @Test("Non-post paths don't parse", arguments: ["README.md", "_posts/2026-06-22.md", "_posts/2026-06-22-.md", "_posts/x-y-z-w.md", "_posts/2026-06-22-a.markdown"])
    func badPaths(_ path: String) {
        #expect(PostPath(path: path) == nil)
    }

    @Test("Dates parse loosely and print zero-padded")
    func dates() {
        #expect(PostDate(parsing: "2019-3-5")?.description == "2019-03-05")
        #expect(PostDate(parsing: "2026-06-22 08:00:00 -0500") == PostDate(year: 2026, month: 6, day: 22))
        #expect(PostDate(parsing: "2026-13-01") == nil)
        #expect(PostDate(parsing: "2026-02-29") == nil)
        #expect(PostDate(parsing: "2026-04-31") == nil)
        #expect(PostDate(parsing: "2024-02-29") == PostDate(year: 2024, month: 2, day: 29))
        #expect(PostDate(parsing: "June 22") == nil)
    }

    @Test("Times after a date parse in the forms Jekyll accepts and print as hh:mm:ss ±hhmm")
    func times() {
        #expect(PostTime(parsingDate: "2026-06-22 08:00:00 -0500") == PostTime(hour: 8, minute: 0, utcOffset: -18_000))
        #expect(PostTime(parsingDate: "2026-06-22T21:05:09+05:30") == PostTime(hour: 21, minute: 5, second: 9, utcOffset: 19_800))
        #expect(PostTime(parsingDate: "2026-06-22 21:05") == PostTime(hour: 21, minute: 5))
        #expect(PostTime(parsingDate: "2026-06-22T21:05:00Z")?.utcOffset == 0)
        #expect(PostTime(parsingDate: "2026-06-22 08:00:00 -06") == PostTime(hour: 8, minute: 0, utcOffset: -21_600))
        #expect(PostTime(parsingDate: "2026-06-22 08:00:00 +0530") == PostTime(hour: 8, minute: 0, utcOffset: 19_800))
        #expect(PostTime(parsingDate: "2026-06-22") == nil)
        #expect(PostTime(parsingDate: "2026-06-22 25:00") == nil)
        #expect(PostTime(hour: 8, minute: 0, utcOffset: -18_000).description == "08:00:00 -0500")
        #expect(PostTime(hour: 21, minute: 5, second: 9, utcOffset: 19_800).description == "21:05:09 +0530")
        #expect(PostTime(hour: 21, minute: 5).description == "21:05:00")
    }

    @Test("A stamp is the date and time in America/Chicago, with its offset")
    func stamp() {
        // 2026-06-23 03:00 UTC is 10 pm on June 22 in Chicago (CDT).
        let stamp = PostDate.stamp(now: Date(timeIntervalSince1970: 1_782_183_600))
        #expect(stamp.date == PostDate(year: 2026, month: 6, day: 22))
        #expect(stamp.time.description == "22:00:00 -0500")
        // December is CST.
        #expect(PostDate.stamp(now: Date(timeIntervalSince1970: 1_796_245_200)).time.utcOffset == -21_600)
        // The site builds in the same zone, so a late stamp keeps its day in the URL.
        #expect(stamp.date.builtDay(time: stamp.time) == stamp.date)
    }

    @Test("Jekyll's day: a time with an offset moves into the build timezone; one without keeps its day")
    func builtDay() throws {
        let dec3 = PostDate(year: 2026, month: 12, day: 3)
        let evening = PostTime(hour: 20, minute: 32, utcOffset: -21_600)
        let utc = TimeZone(identifier: "UTC")!
        #expect(dec3.builtDay(time: evening, in: utc) == PostDate(year: 2026, month: 12, day: 4))
        #expect(dec3.builtDay(time: evening) == dec3)
        // Written in another zone: 00:30 UTC on Dec 3 is 18:30 on Dec 2 in Chicago.
        #expect(dec3.builtDay(time: PostTime(hour: 0, minute: 30, utcOffset: 0)) == PostDate(year: 2026, month: 12, day: 2))
        #expect(dec3.builtDay(time: PostTime(hour: 20, minute: 32)) == dec3)
        #expect(dec3.builtDay(time: nil) == dec3)
        #expect(dec3.builtDay(time: PostTime(hour: 9, minute: 0, utcOffset: -21_600)) == dec3)

        let post = try Post(parsing: "---\nlayout: micro\ndate: 2026-12-03 20:32:00 -0600\n---\nHi\n")
        #expect(post.permalink(filename: "_posts/2026-12-03-Hi.md") == "/2026/12/03/Hi.html")
        #expect(post.permalink(filename: "_posts/2026-12-03-Hi.md", buildTimeZone: utc) == "/2026/12/04/Hi.html")
        let stamped = try Post(parsing: "---\nlayout: micro\ndate: 2026-12-03 20:32:00\n---\nHi\n")
        #expect(stamped.permalink(filename: "_posts/2026-12-03-Hi.md") == "/2026/12/03/Hi.html")
    }

    @Test("The build timezone matches the site's _config.yml")
    func buildTimeZoneMatchesSite() throws {
        let url = Bundle.module.resourceURL!.appending(path: "Fixtures/_config.yml")
        let config = try SiteConfiguration(text: String(contentsOf: url, encoding: .utf8))
        let zone = config.value("timezone")
        // America/Chicago today; no `timezone:` would mean the Pages runner's UTC.
        #expect(TimeZone(identifier: zone.isEmpty ? "UTC" : zone)?.identifier == PostDate.buildTimeZone.identifier)
    }

    @Test("Today is computed in America/Chicago")
    func today() {
        // 2026-06-23 03:00 UTC is still June 22 in Chicago.
        let lateEvening = Date(timeIntervalSince1970: 1_782_183_600)
        #expect(PostDate.today(now: lateEvening) == PostDate(year: 2026, month: 6, day: 22))
    }

    @Test("Typed tags are normalized")
    func tagNormalize() {
        #expect(Tags.normalize("Iron Man") == "ironman")
        #expect(Tags.split("software  mac") == ["software", "mac"])
    }
}

@Suite("Note slugs")
struct NoteSlugTests {
    /// 2:32 PM in Chicago on 2 Dec 2026.
    static let created = Date(timeIntervalSince1970: 1_796_243_520)

    @Test("A note's slug is its first five words, or the time when it starts with an image")
    func noteSlugs() {
        #expect(Slug.make(forNote: "Testing a short note from **Masthead** today.", createdAt: Self.created) == "Testing-a-short-note-from")
        #expect(Slug.make(forNote: "\n![Shuttle]({{site.baseurl}}/images/posts/x.webp)\nOff we go.", createdAt: Self.created) == "1432")
        #expect(Slug.make(forNote: "<div class=\"image-pair\">", createdAt: Self.created) == "1432")
        #expect(Slug.make(forNote: "   ", createdAt: Self.created) == "1432")
    }
}
