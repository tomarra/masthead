import Testing
@testable import Masthead

@Suite("Suggested alt text")
struct AltTextTests {
    @Test func cleansTheModelsReply() {
        #expect(AltTextSuggester.clean("A runner crossing the finish line.") == "A runner crossing the finish line")
        #expect(AltTextSuggester.clean("\"Two swimmers at the start\"") == "Two swimmers at the start")
        #expect(AltTextSuggester.clean("“A bike on a rack”") == "A bike on a rack")
        #expect(AltTextSuggester.clean("Alt text: A medal\non a table.") == "A medal on a table")
        #expect(AltTextSuggester.clean("  Kim at mile 20...  ") == "Kim at mile 20")
    }
}
