import Testing
@testable import SyncEngine

struct ReviewedSiteEditTests {
    @Test func staleReviewCannotOverwriteConcurrentEdit() throws {
        let edit = SiteChores.Edit.reviewed(before: ["_pages/about.md": "old"], after: ["_pages/about.md": "new"], title: "chore: update about")
        #expect(throws: ReviewedEditProblem.self) { try edit.change(["_pages/about.md": "someone else's edit"]) }
        #expect(try edit.change(["_pages/about.md": "old"])["_pages/about.md"] == "new")
    }
    @Test func mergesTagsWithoutRewritingBody() throws {
        let original = "---\nlayout: post\ntags: swift apple\ncustom: keep\n---\n\n{{ raw }}\n"
        let changed = try TagMaintenance.rename("swift", to: "APPLE", files: ["_posts/a.md": original])
        #expect(changed["_posts/a.md"] == original.replacingOccurrences(of: "tags: swift apple", with: "tags: apple"))
    }
}
