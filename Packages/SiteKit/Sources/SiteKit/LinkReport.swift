import Foundation

/// Why lychee counted a link as broken.
public enum LinkStatus: Hashable, Sendable, Codable, CustomStringConvertible {
    /// An HTTP status the workflow doesn't accept, such as 404 or 500.
    case http(Int)
    case timeout
    /// A network error with no status: too many redirects, a bad certificate, DNS.
    case error
    /// Anything else lychee prints in the brackets.
    case other(String)

    init(token: String) {
        if let code = Int(token) {
            self = .http(code)
        } else {
            switch token.uppercased() {
            case "TIMEOUT": self = .timeout
            case "ERR", "ERROR": self = .error
            default: self = .other(token)
            }
        }
    }

    /// "404", "Timeout", "Error".
    public var description: String {
        switch self {
        case .http(let code): String(code)
        case .timeout: "Timeout"
        case .error: "Error"
        case .other(let token): token.capitalized
        }
    }
}

/// One broken link from a "Link Checker Report" issue: where lychee found it, the URL and why it failed.
public struct BrokenLink: Hashable, Sendable, Codable, Identifiable {
    /// The file lychee read, relative to the repo root, such as `_posts/2014-08-15-Photo-Backups.md`.
    public let path: String
    public let url: String
    public let status: LinkStatus
    /// lychee's explanation, such as `Failed: Network error: Forbidden`.
    public let detail: String
    /// `(at 13:182)` in newer lychee reports: the line and column in `path`.
    public let line: Int?
    public let column: Int?

    public var id: String { "\(path) \(url)" }

    public init(path: String, url: String, status: LinkStatus, detail: String = "", line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.url = url
        self.status = status
        self.detail = detail
        self.line = line
        self.column = column
    }
}

/// The "Link Checker Report" issue's body.
///
/// Since tomarra.github.io#113 it ends with the broken links as JSON in a fenced block, which is read
/// first. Older reports are lychee-action's markdown, in two formats: `* [403] [url](url) | reason`,
/// and later `* [TIMEOUT] <url> (at 16:22) | reason`. Only errors and timeouts are broken; redirects
/// are listed too but work, so they're skipped.
public enum LinkCheckReport {
    public static let issueTitle = "Link Checker Report"
    public static let issueLabel = "automated issue"
    public static let workflowFile = "site_link_check.yaml"
    public static let ignoreFile = ".lycheeignore"

    /// Sections whose links work, or were never checked.
    static let skippedSections: Set<String> = ["redirects", "excluded", "successful", "success", "ok"]

    public static func brokenLinks(in body: String) -> [BrokenLink] {
        if let report = MachineReadable(body: body) { return report.links }
        var links: [BrokenLink] = []
        var seen = Set<String>()
        var path: String?
        for rawLine in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                path = nil
                // `### Errors in _posts/x.md`, `### Timeouts in about.md`
                if line.hasPrefix("### "), let match = line.firstMatch(of: /^###\s+(\S+)\s+in\s+(.+)$/) {
                    let kind = match.output.1.lowercased()
                    if !skippedSections.contains(kind) {
                        path = normalize(path: String(match.output.2))
                    }
                }
                continue
            }
            guard let path, line.hasPrefix("* ") || line.hasPrefix("- "),
                  let link = parseItem(String(line.dropFirst(2)), path: path) else { continue }
            if seen.insert(link.id).inserted { links.append(link) }
        }
        return links
    }

    /// `[404] <https://x> (at 3:4) | Not Found`, or `[403] [https://x](https://x) | Forbidden`.
    static func parseItem(_ item: String, path: String) -> BrokenLink? {
        guard let status = item.firstMatch(of: /^\[([^\]]+)\]\s+/) else { return nil }
        var rest = Substring(item[status.range.upperBound...])
        let url: String
        if rest.hasPrefix("<") {
            guard let close = rest.firstIndex(of: ">") else { return nil }
            url = String(rest[rest.index(after: rest.startIndex)..<close])
            rest = rest[rest.index(after: close)...]
        } else if rest.hasPrefix("[") {
            // `[url](url)`: the text and target are the same, and either may hold `]` or `)`.
            var found: String?
            var search = rest.startIndex
            while let separator = rest[search...].range(of: "](") {
                let candidate = String(rest[rest.index(after: rest.startIndex)..<separator.lowerBound])
                let target = rest[separator.upperBound...]
                if target.hasPrefix(candidate + ")") {
                    found = candidate
                    rest = target.dropFirst(candidate.count + 1)
                    break
                }
                search = separator.upperBound
            }
            guard let found else { return nil }
            url = found
        } else {
            let end = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
            url = String(rest[..<end])
            rest = rest[end...]
        }
        guard !url.isEmpty else { return nil }

        var line: Int?, column: Int?
        if let at = rest.firstMatch(of: /^\s*\(at (\d+)(?::(\d+))?\)/) {
            line = Int(at.output.1)
            column = at.output.2.flatMap { Int($0) }
            rest = rest[at.range.upperBound...]
        }
        var detail = ""
        if let bar = rest.range(of: "|") {
            detail = rest[bar.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        return BrokenLink(path: path, url: url, status: LinkStatus(token: String(status.output.1)), detail: detail,
                          line: line, column: column)
    }

    static func normalize(path: String) -> String {
        var path = path.trimmingCharacters(in: .whitespaces)
        while path.hasPrefix("./") { path.removeFirst(2) }
        return path
    }
}

extension LinkCheckReport {
    /// The JSON block the site's link check writes at the end of the report:
    /// `{"version":1,"checked_at":"…","total":194,"links":[{"path","url","status","detail","line","column"}]}`.
    public struct MachineReadable: Hashable, Sendable {
        public let links: [BrokenLink]
        /// When the checker ran; nil in reports written before it recorded that.
        public let checkedAt: Date?
        /// Links checked, broken or not.
        public let total: Int?

        /// The last ```json block in `body` that holds a version-1 report; nil when there's none.
        public init?(body: String) {
            struct Link: Decodable { let path: String; let url: String; let status: String; let detail: String?; let line: Int?; let column: Int? }
            struct Report: Decodable { let version: Int; let checked_at: String?; let total: Int?; let links: [Link] }
            let blocks = body.matches(of: /(?s)```json[ \t]*\r?\n(.*?)\r?\n```/).map { String($0.output.1) }
            guard let report = blocks.reversed().lazy.compactMap({ try? JSONDecoder().decode(Report.self, from: Data($0.utf8)) }).first,
                  report.version == 1
            else { return nil }
            var seen = Set<String>()
            links = report.links.compactMap { link in
                let broken = BrokenLink(path: LinkCheckReport.normalize(path: link.path), url: link.url, status: LinkStatus(token: link.status),
                                        detail: link.detail ?? "", line: link.line, column: link.column)
                return seen.insert(broken.id).inserted ? broken : nil
            }
            checkedAt = report.checked_at.flatMap { try? Date($0, strategy: .iso8601) }
            total = report.total
        }
    }
}

