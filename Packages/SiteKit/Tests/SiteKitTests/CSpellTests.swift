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

    /// The one-line changes between two texts, as (removed, inserted) lines.
    static func lineDiff(_ before: String, _ after: String) -> (removed: [String], inserted: [String]) {
        let diff = after.components(separatedBy: "\n").difference(from: before.components(separatedBy: "\n"))
        var removed: [String] = [], inserted: [String] = []
        for change in diff {
            switch change {
            case .remove(_, let line, _): removed.append(line)
            case .insert(_, let line, _): inserted.append(line)
            }
        }
        return (removed, inserted)
    }

    @Test("Round trip: adding then removing a word gives back the live file byte for byte, wherever it sorts")
    func roundTrip() throws {
        let dictionary = try CSpellDictionary(text: Self.real)
        for word in ["aaa", "masthead", "mmm-hmm", "zzz", "don't"] {
            let added = try dictionary.add(word)
            // Past the end, the old last entry gains its comma; anywhere else nothing else changes.
            #expect(Self.lineDiff(Self.real, added).removed.count == (word == "zzz" ? 1 : 0))
            let restored = try CSpellDictionary(text: added).remove(word)
            #expect(restored == Self.real, "round trip of \(word)")
            #expect(restored.utf8.elementsEqual(Self.real.utf8))
        }
        // An untouched read leaves the text alone, and the last word round-trips too (two lines: the comma moves).
        #expect(dictionary.text == Self.real)
        let last = try #require(dictionary.words.last)
        let without = try dictionary.remove(last)
        #expect(Self.lineDiff(Self.real, without).removed.count == 2)
        #expect(try CSpellDictionary(text: without).add(last) == Self.real)
    }

    @Test("Removing a word from the live file deletes exactly its line")
    func removesOneLine() throws {
        let dictionary = try CSpellDictionary(text: Self.real)
        let updated = try dictionary.remove("bluesky")
        let diff = Self.lineDiff(Self.real, updated)
        #expect(diff.removed == ["    \"bluesky\","] && diff.inserted.isEmpty)
        #expect(try CSpellDictionary(text: updated).words == dictionary.words.filter { $0 != "bluesky" })
        // Removal matches in any case.
        #expect(try CSpellDictionary(text: try dictionary.remove("telemundo")).contains("Telemundo") == false)
        #expect(throws: CSpellDictionary.Problem.notThere("masthead")) { try dictionary.remove("Masthead") }
    }

    @Test("Removing the last word drops the comma before it; removing the only word leaves an empty list")
    func removesAtEnd() throws {
        let text = "{\n  \"words\": [\n    \"alpha\",\n    \"beta\"\n  ],\n  \"x\": 1\n}\n"
        let updated = try CSpellDictionary(text: text).remove("beta")
        #expect(updated == "{\n  \"words\": [\n    \"alpha\"\n  ],\n  \"x\": 1\n}\n")
        let empty = try CSpellDictionary(text: updated).remove("alpha")
        #expect(try CSpellDictionary(text: empty).words.isEmpty)
        #expect(try CSpellDictionary(text: empty).add("Gamma") == updated.replacingOccurrences(of: "alpha", with: "gamma"))
    }

    @Test("Words are stored lowercase, trimmed, one at a time, and only once in any case")
    func rules() throws {
        #expect(try CSpellDictionary.normalized("  Masthead\n") == "masthead")
        #expect(try CSpellDictionary.normalized("Wi-Fi") == "wi-fi")
        #expect(try CSpellDictionary.normalized("O'Brien") == "o'brien")
        #expect(try CSpellDictionary.normalized("Zürich") == "zürich")
        #expect(throws: CSpellDictionary.Problem.empty) { try CSpellDictionary.normalized("   ") }
        #expect(throws: CSpellDictionary.Problem.severalWords) { try CSpellDictionary.normalized("two words") }
        #expect(throws: CSpellDictionary.Problem.invalidCharacters("\"")) { try CSpellDictionary.normalized("say\"") }
        #expect(throws: CSpellDictionary.Problem.invalidCharacters(".")) { try CSpellDictionary.normalized("e.g.") }

        let dictionary = try CSpellDictionary(text: Self.real)
        #expect(throws: CSpellDictionary.Problem.alreadyThere("wwdc")) { try dictionary.add("WWDC") }
        #expect(throws: CSpellDictionary.Problem.alreadyThere("telemundo")) { try dictionary.add("telemundo") }
        let added = try dictionary.add("  NEWWORD ")
        #expect(Self.lineDiff(Self.real, added).inserted == ["    \"newword\","])
    }

    @Test("A word that breaks the lowercase rule is rewritten in place, a one-line change")
    func lowercases() throws {
        let dictionary = try CSpellDictionary(text: Self.real)
        #expect(dictionary.notLowercase == ["Telemundo"])
        let updated = try dictionary.lowercasing("Telemundo")
        let diff = Self.lineDiff(Self.real, updated)
        #expect(diff.removed == ["    \"Telemundo\","] && diff.inserted == ["    \"telemundo\","])
        #expect(try CSpellDictionary(text: updated).notLowercase.isEmpty)
        #expect(try dictionary.lowercasing("wwdc") == Self.real)
    }

    @Test("A words array that isn't one word per line isn't edited")
    func unsupportedLayouts() throws {
        for text in ["{\"words\": [\"a\", \"b\"]}", "{\n  \"words\": [\n    \"a\", \"b\"\n  ]\n}", "{\"language\": \"en\"}"] {
            let dictionary = try CSpellDictionary(text: text)
            #expect(throws: CSpellDictionary.Problem.unsupportedLayout) { try dictionary.add("zed") }
            #expect(dictionary.adding("zed") == nil)
        }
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
