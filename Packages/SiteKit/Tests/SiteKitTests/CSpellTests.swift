import Foundation
import Testing
@testable import SiteKit

@Suite("The cspell dictionary")
struct CSpellTests {
    static let real = try! String(contentsOf: Bundle.module.resourceURL!.appending(path: "Fixtures/cspell.json"), encoding: .utf8)

    @Test("Reads the site's word list")
    func reads() throws {
        let dictionary = try CSpellDictionary(text: Self.real)
        #expect(dictionary.words.count > 100)
        #expect(dictionary.contains("WWDC"))
        #expect(!dictionary.contains("masthead"))
    }

    @Test("Adding a word to the real file changes exactly one line, in alphabetical order, lowercase")
    func addsOneLine() throws {
        let dictionary = try CSpellDictionary(text: Self.real)
        let updated = try #require(dictionary.adding("Masthead"))
        let before = Self.real.components(separatedBy: "\n"), after = updated.components(separatedBy: "\n")
        #expect(after.count == before.count + 1)
        let diff = after.difference(from: before)
        #expect(diff.count == 1)
        guard case .insert(_, let line, _) = diff.first else { Issue.record("not an insertion"); return }
        #expect(line == "    \"masthead\",")
        let words = try CSpellDictionary(text: updated).words
        let i = try #require(words.firstIndex(of: "masthead"))
        #expect(words[i - 1].lowercased() < "masthead" && words[i + 1].lowercased() > "masthead")
        #expect(dictionary.adding("wwdc") == nil)
    }

    @Test("A word past the end of the list keeps the JSON valid")
    func addsAtEnd() throws {
        let text = "{\n  \"words\": [\n    \"alpha\",\n    \"beta\"\n  ],\n  \"x\": 1\n}\n"
        let updated = try #require(try CSpellDictionary(text: text).adding("zulu"))
        #expect(updated == "{\n  \"words\": [\n    \"alpha\",\n    \"beta\",\n    \"zulu\"\n  ],\n  \"x\": 1\n}\n")
        #expect(try CSpellDictionary(text: updated).words == ["alpha", "beta", "zulu"])
        let first = try #require(try CSpellDictionary(text: text).adding("Aardvark"))
        #expect(try CSpellDictionary(text: first).words == ["aardvark", "alpha", "beta"])
    }

    @Test("cspell annotations parse into the word and its suggestions")
    func annotations() {
        #expect(SpellingIssue(annotation: "Unknown word (Runna)") == SpellingIssue(word: "Runna"))
        #expect(SpellingIssue(annotation: "Misspelled word (certianly) Suggestions: (certainly*)") ==
            SpellingIssue(word: "certianly", suggestions: ["certainly"]))
        #expect(SpellingIssue(annotation: "Unknown word (teh) Suggestions: (the*, tea, ten)")?.suggestions == ["the", "tea", "ten"])
        #expect(SpellingIssue(annotation: "7 spelling issues found in 1 of the 97 files checked.") == nil)
    }
}
