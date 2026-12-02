import Testing
@testable import EditorKit

@Suite("Reading stats")
struct ReadingStatsTests {
    @Test("Read time follows the site's formula", arguments: [(0, 1), (359, 1), (360, 2), (539, 2), (540, 3), (2340, 13)])
    func minutes(words: Int, minutes: Int) {
        #expect(ReadingStats(words: words).minutes == minutes)
    }

    @Test("Words are whitespace-separated runs")
    func counting() {
        #expect(ReadingStats(markdown: "Every race  teaches\nyou\n\nsomething.").words == 5)
    }
}
