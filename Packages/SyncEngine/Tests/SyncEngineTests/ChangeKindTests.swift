import SiteKit
import Testing
@testable import SyncEngine

@Suite("Branch and PR naming")
struct ChangeKindTests {
    static let date = PostDate(year: 2026, month: 6, day: 22)

    @Test("Names match the spec's table")
    func naming() {
        let post = ChangeKind.newPost(PostPath(date: Self.date, slug: "2026-Happy-Valley-70.3"), title: "2026 Happy Valley 70.3 Race Recap")
        #expect(post.branchName == "post/2026-06-22-2026-Happy-Valley-70.3")
        #expect(post.pullRequestTitle == "feat: 2026 Happy Valley 70.3 Race Recap")

        let edit = ChangeKind.editPost(slug: "Artemis-II", title: "I Finally Got to Watch a Moon Mission")
        #expect(edit.branchName == "edit/Artemis-II")
        #expect(edit.pullRequestTitle == "fix: update I Finally Got to Watch a Moon Mission")

        let chore = ChangeKind.chore(topic: "dictionary", summary: "add words to cspell", date: Self.date)
        #expect(chore.branchName == "chore/dictionary-2026-06-22")
        #expect(chore.pullRequestTitle == "chore: add words to cspell")

        let links = ChangeKind.linkFixes(date: Self.date)
        #expect(links.branchName == "fix/links-2026-06-22")
        #expect(links.pullRequestTitle == "fix: repair broken links")
    }
}
