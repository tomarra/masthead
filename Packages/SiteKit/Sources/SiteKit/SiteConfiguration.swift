import Foundation
import Yams

/// Edits only supported scalar values; the rest of the configuration stays byte-for-byte intact.
public struct SiteConfiguration {
    public private(set) var text: String
    public static let fields = ["title", "description", "hero.hero__title", "hero.hero__description", "hero.hero__image", "paginate"]
    public init(text: String) throws {
        guard try Yams.compose(yaml: text)?.mapping != nil else { throw Problem.invalid }
        self.text = text
    }
    public enum Problem: Error, LocalizedError {
        case invalid, unsupported(String)
        public var errorDescription: String? {
            switch self {
            case .invalid: "The site configuration is not valid YAML."
            case .unsupported(let key): "Cannot safely edit \(key) in this format. No changes were made."
            }
        }
    }
    private func node(_ path: String) throws -> Node? {
        var node = try Yams.compose(yaml: text)
        for key in path.split(separator: ".") { node = node?.mapping?[String(key)] }
        return node
    }
    public func value(_ path: String) -> String { (try? node(path))?.scalar?.string ?? "" }

    public struct SocialLink: Equatable, Sendable, Identifiable {
        public var id = UUID()
        public var icon: String
        public var label: String
        public var link: String
        public init(icon: String = "", label: String = "", link: String = "") {
            self.icon = icon; self.label = label; self.link = link
        }
    }
    public func socialLinks() throws -> [SocialLink] {
        guard let sequence = try node("social")?.sequence else { throw Problem.unsupported("social") }
        return try sequence.map { item in
            guard let map = item.mapping, let icon = map["icon"]?.scalar?.string,
                  let label = map["label"]?.scalar?.string, let link = map["link"]?.scalar?.string,
                  map.count == 3 else { throw Problem.unsupported("social") }
            return SocialLink(icon: icon, label: label, link: link)
        }
    }
    public mutating func setSocialLinks(_ links: [SocialLink]) throws {
        let old = try socialLinks()
        if old.map({ [$0.icon, $0.label, $0.link] }) == links.map({ [$0.icon, $0.label, $0.link] }) { return }
        guard links.allSatisfy({ !$0.label.isEmpty && ["https", "http"].contains(URL(string: $0.link)?.scheme ?? "") }) else {
            throw Problem.unsupported("social links (use a label and an HTTP or HTTPS URL)")
        }
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0 == "social:" || $0 == "social: []" }) else { throw Problem.unsupported("social") }
        var end = start + 1
        while end < lines.count, lines[end].hasPrefix(" ") { end += 1 }
        let oldLines = Array(lines[(start + 1)..<end])
        // Refuse unfamiliar comment-bearing flow syntax rather than erase its comments.
        guard !oldLines.contains(where: Self.hasComment) else { throw Problem.unsupported("social comments") }
        let replacement = links.isEmpty ? ["social: []"] : ["social:"] + links.map {
            "  - { icon: " + FrontMatter.doubleQuoted($0.icon) + ", label: " + FrontMatter.doubleQuoted($0.label) + ", link: " + FrontMatter.doubleQuoted($0.link) + " }"
        }
        lines.replaceSubrange(start..<end, with: replacement)
        let candidate = lines.joined(separator: "\n")
        let result = try SiteConfiguration(text: candidate).socialLinks()
        guard result.map({ [$0.icon, $0.label, $0.link] }) == links.map({ [$0.icon, $0.label, $0.link] }) else {
            throw Problem.unsupported("social")
        }
        text = candidate
    }

    /// A YAML comment on the line: a `#` at its start or after whitespace, outside quotes. A `#` in a
    /// URL (`https://x.com/#about`) isn't one.
    static func hasComment(_ line: String) -> Bool {
        var quote: Character?
        var previous: Character = " "
        var escaped = false
        for ch in line {
            if let open = quote {
                if open == "\"", ch == "\\", !escaped { escaped = true; previous = ch; continue }
                if ch == open, !escaped { quote = nil }
                escaped = false
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "#", previous == " " || previous == "\t" {
                return true
            }
            previous = ch
        }
        return false
    }

    public mutating func set(_ value: String, for path: String) throws {
        guard Self.fields.contains(path), let scalar = try node(path)?.scalar, let mark = scalar.mark else {
            throw Problem.unsupported(path)
        }
        if scalar.string == value { return }
        guard scalar.style != .literal, scalar.style != .folded else { throw Problem.unsupported(path) }
        var lines = text.components(separatedBy: "\n")
        let index = mark.line - 1
        let line = lines[index]
        let start = line.unicodeScalars.index(line.unicodeScalars.startIndex, offsetBy: mark.column - 1)
        let prefix = String(line.unicodeScalars[..<start])
        let tail = String(line.unicodeScalars[start...])
        // Find a comment outside quoted strings; leave its whitespace and text unchanged.
        var quote: Character?; var escaped = false; var comment: String.Index?
        for i in tail.indices {
            let ch = tail[i]
            if escaped { escaped = false; continue }
            if ch == "\\", quote == "\"" { escaped = true; continue }
            if let q = quote {
                if q == "'", ch == "'", tail.index(after: i) < tail.endIndex, tail[tail.index(after: i)] == "'" {
                    escaped = true; continue
                }
                if ch == q { quote = nil }
                continue
            }
            if i == tail.startIndex, ch == "\"" || ch == "'" { quote = ch; continue }
            if ch == "#", i == tail.startIndex || tail[tail.index(before: i)].isWhitespace { comment = i; break }
        }
        var suffix = ""
        if let comment {
            var start = comment
            while start > tail.startIndex, tail[tail.index(before: start)].isWhitespace { start = tail.index(before: start) }
            suffix = String(tail[start...])
        } else if line.hasSuffix("\r") { suffix = "\r" }
        let encoded: String
        if path == "paginate" {
            guard let count = Int(value), (1...100).contains(count) else { throw Problem.unsupported(path) }
            encoded = String(count)
        } else { encoded = FrontMatter.doubleQuoted(value) }
        lines[index] = prefix + encoded + suffix
        let candidate = lines.joined(separator: "\n")
        let checked = try SiteConfiguration(text: candidate)
        guard checked.value(path) == value else { throw Problem.unsupported(path) }
        text = candidate
    }
}
