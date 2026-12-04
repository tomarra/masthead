import Foundation

public enum PostLayout: Hashable, Sendable {
    case post
    case linkPost
    /// Short posts with no title, shown in the app as "Note".
    case micro
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "post": self = .post
        case "link_post": self = .linkPost
        case "micro": self = .micro
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .post: "post"
        case .linkPost: "link_post"
        case .micro: "micro"
        case .other(let value): value
        }
    }
}

extension PostLayout {
    /// Front-matter keys only some types use.
    static let typeSpecificKeys = ["title", "description", "link_url", "image"]

    /// The type-specific keys this type uses, or nil for a layout the app doesn't know.
    var frontMatterKeys: Set<String>? {
        switch self {
        case .post: ["title", "description", "image"]
        case .linkPost: ["title", "link_url"]
        case .micro: []
        case .other: nil
        }
    }
}

public enum PostParseError: Error, Equatable {
    /// The file doesn't start with a `---` line.
    case missingFrontMatter
    /// There's no closing `---` line.
    case unterminatedFrontMatter
}

/// A Jekyll post: front matter plus the markdown body, exactly as stored in `_posts/`.
///
/// `serialized()` reproduces the original bytes until a field is changed, and a change touches only
/// that field's line. The body is kept as text and never regenerated.
public struct Post: Equatable, Sendable {
    public var frontMatter: FrontMatter
    /// Everything after the closing `---` line.
    public var body: String
    /// The fence lines as written, including their line terminators.
    private let openingFence: String
    private let closingFence: String

    public init(parsing text: String) throws(PostParseError) {
        // Split on \n only; a CRLF file keeps its \r at the end of each line.
        // Split bytes, not Characters: Swift treats "\r\n" as one Character.
        var lines = text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        guard let first = lines.first, FrontMatter.trimCR(first) == "---", lines.count > 1 else {
            throw .missingFrontMatter
        }
        lines.removeFirst()
        guard let close = lines.firstIndex(where: { FrontMatter.trimCR($0) == "---" }) else {
            throw .unterminatedFrontMatter
        }
        openingFence = first + "\n"
        frontMatter = FrontMatter(lines: Array(lines[..<close]))
        let rest = lines[(close + 1)...]
        // The closing fence ends with \n unless it is the very end of the file.
        closingFence = lines[close] + (rest.isEmpty ? "" : "\n")
        body = rest.joined(separator: "\n")
    }

    public init(data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        try self.init(parsing: text)
    }

    /// A new post written in the site's house style.
    public init(layout: PostLayout, body: String = "") {
        openingFence = "---\n"
        closingFence = "---\n"
        frontMatter = FrontMatter(lines: ["layout: \(layout.rawValue)"])
        self.body = body.isEmpty ? "" : "\n" + body
    }

    public func serialized() -> String {
        var out = openingFence
        for line in frontMatter.lines {
            out += line
            out += "\n"
        }
        return out + closingFence + body
    }

    public func serializedData() -> Data {
        Data(serialized().utf8)
    }

    // MARK: Typed fields

    public var layout: PostLayout? {
        get { frontMatter.string("layout").map(PostLayout.init(rawValue:)) }
        set { frontMatter.setString(newValue?.rawValue, for: "layout") }
    }

    /// Changes the type and the front matter with it: keys the new type doesn't use (a note's title,
    /// a link post's description or cover image, a post's `link_url`) come out, and `restoring` puts back
    /// any the new type does use that aren't already there. Returns what came out, so switching back
    /// can restore it. A custom layout keeps every key.
    @discardableResult
    public mutating func changeLayout(to newLayout: PostLayout, restoring: [String: String] = [:]) -> [String: String] {
        layout = newLayout
        guard let kept = newLayout.frontMatterKeys else { return [:] }
        var removed: [String: String] = [:]
        for key in PostLayout.typeSpecificKeys where !kept.contains(key) {
            guard let value = frontMatter.string(key) else { continue }
            removed[key] = value
            frontMatter.remove(key)
        }
        for key in PostLayout.typeSpecificKeys where kept.contains(key) && frontMatter.string(key) == nil {
            if let value = restoring[key] { frontMatter.setString(value, for: key) }
        }
        return removed
    }

    public var title: String? {
        get { frontMatter.string("title") }
        set { frontMatter.setString(newValue, for: "title") }
    }

    public var description: String? {
        get { frontMatter.string("description") }
        set { frontMatter.setString(newValue, for: "description") }
    }

    public var linkURL: String? {
        get { frontMatter.string("link_url") }
        set { frontMatter.setString(newValue, for: "link_url") }
    }

    /// The hero image: a bare filename in `images/posts/`.
    public var image: String? {
        get { frontMatter.string("image") }
        set { frontMatter.setString(newValue, for: "image") }
    }

    /// The calendar date. Setting a new day keeps any time already written after it.
    public var date: PostDate? {
        get { frontMatter.string("date").flatMap(PostDate.init(parsing:)) }
        set {
            // `2017-12-2` and `2017-12-02` are the same date; leave the hand-written form alone.
            if newValue == date, newValue != nil { return }
            frontMatter.setString(newValue.map { Self.dateText($0, time) }, for: "date")
        }
    }

    /// The time written after the date, if any. Setting it needs a date to go with.
    public var time: PostTime? {
        get { frontMatter.string("date").flatMap(PostTime.init(parsingDate:)) }
        set {
            guard let date, newValue != time else { return }
            frontMatter.setString(Self.dateText(date, newValue), for: "date")
        }
    }

    /// `2026-12-03`, or `2026-12-03 14:32:00 -0600` with a time.
    static func dateText(_ date: PostDate, _ time: PostTime?) -> String {
        time.map { "\(date) \($0)" } ?? date.description
    }

    /// Tags, stored in the file as one space-separated string.
    public var tags: [String] {
        get {
            guard let node = frontMatter.node("tags") else { return [] }
            if let sequence = node.sequence {
                return sequence.compactMap { $0.scalar?.string }
            }
            return Tags.split(node.scalar?.string ?? "")
        }
        set {
            frontMatter.setString(newValue.isEmpty ? nil : newValue.joined(separator: " "), for: "tags")
        }
    }
}
