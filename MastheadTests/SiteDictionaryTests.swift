import Foundation
import GitHubKit
import SiteKit
import SyncEngine
import Testing
@testable import Masthead

@MainActor
@Suite("Site › Dictionary")
struct SiteDictionaryTests {
    static let path = CSpellDictionary.path
    static let cspell = "{\n  \"words\": [\n    \"alpha\",\n    \"Telemundo\",\n    \"zulu\"\n  ]\n}\n"

    func setup() -> (SiteDictionary, InMemoryGitHub) {
        let github = InMemoryGitHub(main: [Self.path: Self.cspell])
        let site = SiteMaintenance(remote: github, now: { Date(timeIntervalSince1970: 1_796_342_400) })
        return (site.dictionary, github)
    }

    @Test("Loads main's words when no chore PR is open, and searches them")
    func loads() async {
        let (dictionary, _) = setup()
        await dictionary.load()
        #expect(dictionary.words == ["alpha", "Telemundo", "zulu"])
        #expect(dictionary.added.isEmpty && dictionary.removed.isEmpty)
        #expect(dictionary.maintenance.pullRequest == nil)
        dictionary.search = "TELE"
        #expect(dictionary.visibleWords == ["Telemundo"])
    }

    @Test("Typed words are checked before sending: lowercase duplicates and non-words are refused")
    func validates() async {
        let (dictionary, github) = setup()
        await dictionary.load()
        #expect(dictionary.problem(adding: "Masthead") == nil)
        #expect(dictionary.problem(adding: "ALPHA") != nil)
        #expect(dictionary.problem(adding: "telemundo") != nil)
        #expect(dictionary.problem(adding: "two words") != nil)
        #expect(await dictionary.add("two words") == false)
        #expect(dictionary.problem != nil)
        #expect(github.branchNames == ["main"])
    }

    @Test("Add and remove land on one chore PR, and the list shows what it changes")
    func editsOnChorePR() async throws {
        let (dictionary, github) = setup()
        await dictionary.load()
        #expect(await dictionary.add("Masthead"))
        let pr = try #require(dictionary.maintenance.pullRequest)
        #expect(pr.title == "chore: update the spelling dictionary")
        #expect(dictionary.words == ["alpha", "masthead", "Telemundo", "zulu"])
        #expect(dictionary.added == ["masthead"])

        await dictionary.remove("zulu")
        #expect(dictionary.removed == ["zulu"])
        await dictionary.lowercase("Telemundo")
        #expect(dictionary.words == ["alpha", "masthead", "telemundo"])
        #expect(github.pull(pr.number)?.headRef == pr.headRef)
        #expect(github.calls.filter { $0.hasPrefix("openPullRequest ") }.count == 1)
        #expect(github.files(on: "main")[Self.path] == Self.cspell)

        await dictionary.restore("zulu")
        #expect(dictionary.removed.isEmpty)
        #expect(github.files(on: pr.headRef)[Self.path] == "{\n  \"words\": [\n    \"alpha\",\n    \"masthead\",\n    \"telemundo\",\n    \"zulu\"\n  ]\n}\n")
    }

    @Test("Merging the chore PR puts the words on main and the next edit starts a new PR")
    func merges() async throws {
        let (dictionary, github) = setup()
        let site = dictionary.maintenance
        await dictionary.load()
        #expect(await dictionary.add("beta"))
        let pr = try #require(site.pullRequest)
        let head = try #require(github.head(pr.headRef))
        github.setChecks([CheckRun(id: 1, name: "Validate Spelling", outcome: .success, annotationCount: 0)], on: head)
        await site.refresh()
        #expect(site.status?.stage == .readyToMerge)
        await site.merge()
        #expect(github.pull(pr.number)?.state == .merged)
        #expect(github.files(on: "main")[Self.path]?.contains("\"beta\"") == true)
        #expect(site.status?.stage == .merged)
        await dictionary.load()
        #expect(dictionary.added.isEmpty)
        #expect(dictionary.words.contains("beta"))

        #expect(await dictionary.add("gamma"))
        #expect(site.pullRequest?.number != pr.number)
    }

    @Test("Asset changes refresh chore PR status and surface reviewed-edit errors")
    func applyAssetsRefreshesStatus() async throws {
        let github = InMemoryGitHub(main: ["assets/Tom_Arra_Resume.pdf": "%PDF-old"])
        let site = SiteMaintenance(remote: github, now: { Date(timeIntervalSince1970: 1_796_342_400) })
        let head = try #require(github.head("main"))
        let ok = await site.applyAssets(
            additions: [FileAddition(path: "assets/Tom_Arra_Resume.pdf", contents: Data("%PDF-new".utf8))],
            deletions: [], expectedHead: head
        )
        #expect(ok)
        #expect(site.pullRequest != nil)
        #expect(site.status != nil)

        let stale = await site.applyAssets(
            additions: [FileAddition(path: "assets/Tom_Arra_Resume.pdf", contents: Data("%PDF-newer".utf8))],
            deletions: [], expectedHead: head
        )
        #expect(!stale)
        #expect(site.problem == ReviewedEditProblem.changed.errorDescription)
    }
}
