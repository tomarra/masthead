import Foundation

/// A post's calendar date: the `YYYY-MM-DD` in the filename and the URL. The front matter may add
/// a time after it (`PostTime`).
public struct PostDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// The site's timezone. Publish stamps "today" here.
    public static let siteTimeZone = TimeZone(identifier: "America/Chicago")!

    /// The timezone Jekyll builds the site in: `_config.yml`'s `timezone:`, or the Pages runner's UTC
    /// when it sets none (it doesn't today). Jekyll moves a front-matter time with an offset into this
    /// zone before taking the URL's day, so `20:32:00 -0600` on Dec 3 is built as `/12/04/` in UTC.
    /// A fixture test fails if the site's `timezone:` stops matching this.
    public static let buildTimeZone = TimeZone(identifier: "UTC")!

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

    /// The date and time it is now in the site's timezone, as Publish stamps them. The time carries
    /// no offset: Jekyll reads it in its build timezone and keeps the day, so the URL always matches
    /// the filename. With an offset, an evening post would go live under the next day's URL whenever
    /// the build timezone (`buildTimeZone`) isn't the site's.
    public static func stamp(now: Date = .now, in timeZone: TimeZone = siteTimeZone) -> (date: PostDate, time: PostTime) {
        let time = PostTime(now: now, in: timeZone)
        return (today(now: now, in: timeZone), PostTime(hour: time.hour, minute: time.minute, second: time.second))
    }

    /// The day Jekyll builds for this date and time: a time with an offset is moved into
    /// `buildTimeZone` first; a time without one, or no time, keeps the written day.
    public func builtDay(time: PostTime?, in buildTimeZone: TimeZone = PostDate.buildTimeZone) -> PostDate {
        guard let time, let offset = time.utcOffset, let zone = TimeZone(secondsFromGMT: offset) else { return self }
        var written = Calendar(identifier: .gregorian)
        written.timeZone = zone
        let components = DateComponents(year: year, month: month, day: day,
                                        hour: time.hour, minute: time.minute, second: time.second)
        guard let instant = written.date(from: components) else { return self }
        return PostDate.today(now: instant, in: buildTimeZone)
    }

    /// `YYYY-MM-DD`, zero-padded.
    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (a: PostDate, b: PostDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}

/// The time after a front-matter date, as in `date: 2026-12-03 14:32:00 -0600`. Jekyll reads it in the
/// site's `timezone:` and uses it to order posts and in the feeds; the URL keeps only the date.
public struct PostTime: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let hour: Int
    public let minute: Int
    public let second: Int
    /// Seconds east of UTC, or nil when the file gives no offset (Jekyll then uses the site's timezone).
    public let utcOffset: Int?

    public init(hour: Int, minute: Int, second: Int = 0, utcOffset: Int? = nil) {
        self.hour = hour
        self.minute = minute
        self.second = second
        self.utcOffset = utcOffset
    }

    public init(now: Date = .now, in timeZone: TimeZone = PostDate.siteTimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute, .second], from: now)
        self.init(hour: c.hour!, minute: c.minute!, second: c.second!, utcOffset: timeZone.secondsFromGMT(for: now))
    }

    /// The time in a front-matter date: `2026-12-03 14:32`, `2026-12-03 14:32:00 -0600`,
    /// `2026-12-03T14:32:00-06:00` and the like. Nil for a bare date or anything unreadable.
    public init?(parsingDate text: String) {
        let pattern = /^\s*\d{4}-\d{1,2}-\d{1,2}(?:[Tt]|\s+)(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?\s*$/
        guard let m = text.wholeMatch(of: pattern), let h = Int(m.output.1), let min = Int(m.output.2),
              (0...23).contains(h), (0...59).contains(min) else { return nil }
        let sec = m.output.3.flatMap { Int($0) } ?? 0
        var offset: Int?
        if let zone = m.output.4 {
            if zone == "Z" {
                offset = 0
            } else {
                // `-0600`, `-06:00` or just `-06`.
                let digits = zone.dropFirst().filter(\.isNumber)
                let minutes = digits.count > 2 ? Int(digits.suffix(2)) ?? 0 : 0
                let value = (Int(digits.prefix(2)) ?? 0) * 3600 + minutes * 60
                offset = zone.first == "-" ? -value : value
            }
        }
        self.init(hour: h, minute: min, second: sec, utcOffset: offset)
    }

    /// `14:32:00 -0600`, or `14:32:00` with no offset.
    public var description: String {
        let clock = String(format: "%02d:%02d:%02d", hour, minute, second)
        guard let utcOffset else { return clock }
        let sign = utcOffset < 0 ? "-" : "+"
        let minutes = abs(utcOffset) / 60
        return clock + String(format: " %@%02d%02d", sign, minutes / 60, minutes % 60)
    }

    /// Clock order within one day. Posts on a day share the site's timezone, so offsets aren't compared.
    public static func < (a: PostTime, b: PostTime) -> Bool {
        (a.hour, a.minute, a.second) < (b.hour, b.minute, b.second)
    }
}
