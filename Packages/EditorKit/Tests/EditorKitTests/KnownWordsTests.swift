import Testing
@testable import EditorKit

@Suite("Known words")
struct KnownWordsTests {
    @Test("Each cspell word is known in every case cspell accepts")
    func variants() {
        #expect(KnownWords.variants(of: ["nittany", "Zwift"]) == ["nittany", "Nittany", "NITTANY", "zwift", "Zwift", "ZWIFT"])
        #expect(KnownWords.variants(of: []).isEmpty)
    }
}
