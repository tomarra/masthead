import Foundation

/// Word count and read time, matching the site's Liquid: under 360 words is 1 min, otherwise words ÷ 180.
public struct ReadingStats: Hashable, Sendable {
    public let words: Int

    public init(markdown: String) {
        // Liquid's number_of_words counts whitespace-separated runs.
        words = markdown.split(whereSeparator: \.isWhitespace).count
    }

    public init(words: Int) {
        self.words = words
    }

    public var minutes: Int {
        words < 360 ? 1 : words / 180
    }
}
