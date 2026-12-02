import Foundation

/// A post's calendar date. The site writes dates as `YYYY-MM-DD` with no time.
public struct PostDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// The site's timezone. Publish stamps "today" here.
    public static let siteTimeZone = TimeZone(identifier: "America/Chicago")!

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Reads `YYYY-M-D` or `YYYY-MM-DD`, optionally followed by a time, which is ignored.
    public init?(parsing text: String) {
        let datePart = text.split(whereSeparator: { $0 == " " || $0 == "T" }).first ?? ""
        let parts = datePart.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        self.init(year: y, month: m, day: d)
    }

    /// Today's date in the site's timezone.
    public static func today(now: Date = .now, in timeZone: TimeZone = siteTimeZone) -> PostDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        return PostDate(year: c.year!, month: c.month!, day: c.day!)
    }

    /// `YYYY-MM-DD`, zero-padded.
    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (a: PostDate, b: PostDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}
