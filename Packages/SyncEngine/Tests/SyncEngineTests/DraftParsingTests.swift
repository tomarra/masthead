import Foundation
import SiteKit
import Testing
@testable import SyncEngine

@Suite("A draft's parsed post follows its text")
struct DraftParsingTests {
    @Test("Editing, decoding and comparing keep the parsed post in step with the text")
    func followsText() throws {
        var draft = Draft.new(layout: .post, now: DraftSyncTests.now)
        #expect(draft.title == nil)

        var post = try #require(draft.post)
        post.title = "Race Day"
        post.body = "\n![Bike]({{site.baseurl}}/images/posts/Bike.webp)\n"
        draft.text = post.serialized()
        #expect(draft.title == "Race Day")
        #expect(draft.referencedImages == ["Bike.webp"])

        let decoded = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        #expect(decoded == draft)
        #expect(decoded.title == "Race Day")
        #expect(decoded.referencedImages == ["Bike.webp"])

        draft.text = "no front matter"
        #expect(draft.post == nil)
        #expect(draft.referencedImages.isEmpty)
        #expect(draft.body == "no front matter")
    }
}
