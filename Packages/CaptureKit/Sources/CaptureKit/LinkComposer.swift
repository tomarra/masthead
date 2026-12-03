import Foundation

/// What a share extension was handed, already read out of its `NSExtensionItem`s. Plain values, so
/// the composer logic below is testable without an extension context.
public struct SharedLinkInput: Hashable, Sendable {
    /// Shared URLs, in the order they came. Only `http`/`https` ones are used.
    public var urls: [URL]
    /// Title candidates, best first: Safari's `document.title`, `LPLinkMetadata.title`, the
    /// item's `attributedTitle`, its `attributedContentText`.
    public var titles: [String]
    /// Shared text: a page selection, or text that may only hold the URL.
    public var texts: [String]

    public init(urls: [URL] = [], titles: [String] = [], texts: [String] = []) {
        self.urls = urls
        self.titles = titles
        self.texts = texts
    }
}

/// The link-post composer the URL share extension shows: title, `link_url`, commentary and tags.
/// It starts from what was shared and becomes a `.linkPost` `PendingCapture`.
public struct LinkComposer: Hashable, Sendable {
    public var title: String
    public var linkURL: String
    /// Markdown. A shared selection starts here as a blockquote, followed by a blank line.
    public var commentary: String
    /// Space-separated, as typed.
    public var tags: String

    public init(title: String = "", linkURL: String = "", commentary: String = "", tags: String = "") {
        self.title = title
        self.linkURL = linkURL
        self.commentary = commentary
        self.tags = tags
    }

    /// Prefills the composer: the first web URL (or one found in shared text), the first usable
    /// title or else the URL's host, and any other shared text as a blockquote.
    public init(_ input: SharedLinkInput) {
        let url = input.urls.first(where: Self.isWeb) ?? input.texts.lazy.compactMap(Self.firstWebURL).first
        let link = url?.absoluteString ?? ""
        let title = Self.title(from: input.titles, url: url)

        var quotes: [String] = []
        for text in input.texts {
            var text = text
            if !link.isEmpty { text = text.replacingOccurrences(of: link, with: "") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Text that was only the URL, or only the title, isn't a selection.
            guard !trimmed.isEmpty, Self.collapsed(trimmed) != title,
                  Self.firstWebURL(in: trimmed)?.absoluteString != trimmed
            else { continue }
            let quote = Self.blockquote(trimmed)
            if !quotes.contains(quote) { quotes.append(quote) }
        }
        let commentary = quotes.isEmpty ? "" : quotes.joined(separator: "\n\n") + "\n\n"
        self.init(title: title, linkURL: link, commentary: commentary)
    }

    /// True when `linkURL` is an `http` or `https` URL with a host.
    public var canSave: Bool {
        URL(string: linkURL.trimmingCharacters(in: .whitespacesAndNewlines)).map(Self.isWeb) ?? false
    }

    /// The tags field split on spaces and commas, without `#`, de-duplicated ignoring case.
    public var tagList: [String] {
        var seen = Set<String>()
        return tags.split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map { String($0.drop { $0 == "#" }) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The capture to save. An empty title falls back to the link's host.
    public func capture(id: UUID = UUID(), createdAt: Date = .now) -> PendingCapture {
        let link = linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var title = Self.collapsed(title)
        if title.isEmpty { title = URL(string: link).map(Self.hostTitle) ?? "" }
        return PendingCapture(
            id: id, kind: .linkPost, title: title.isEmpty ? nil : title, linkURL: link,
            body: commentary, tags: tagList, createdAt: createdAt
        )
    }

    // MARK: Pieces

    /// Markdown blockquote: `> ` before each line, a bare `>` for blank lines, runs of blank lines
    /// collapsed to one, trailing spaces dropped.
    public static func blockquote(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(line)
            while let last = line.last, last.isWhitespace { line.removeLast() }
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
    }

    /// The first candidate that isn't empty or just the URL, on one line; else the URL's host.
    public static func title(from candidates: [String], url: URL?) -> String {
        for candidate in candidates {
            let title = collapsed(candidate)
            if title.isEmpty || title == url?.absoluteString || firstWebURL(in: title)?.absoluteString == title { continue }
            return title
        }
        return url.map(hostTitle) ?? ""
    }

    /// `www.example.com` → `example.com`.
    static func hostTitle(_ url: URL) -> String {
        let host = url.host() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !(url.host() ?? "").isEmpty
    }

    static func firstWebURL(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).lazy.compactMap(\.url).first(where: isWeb)
    }
}
