import CaptureKit
import Foundation

/// Turns what Shortcuts or Siri passed to an intent (CaptureIntents.swift) into a `PendingCapture`.
/// Kept apart from the AppIntents wrappers so it can be tested without running an intent. The
/// capture then goes through `CaptureStore` and becomes a draft on the app's usual import path.
enum IntentCapture {
    enum Problem: Error, Equatable, CustomLocalizedStringResourceConvertible {
        case emptyNote
        case invalidURL(String)
        /// This process can't reach the App Group container, so there's nowhere to leave the capture.
        case noSharedStorage

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .emptyNote:
                "The note is empty. Give Masthead some text to save."
            case .invalidURL(let url):
                "“\(url)” isn't a web address Masthead can link to. Use a full http or https URL."
            case .noSharedStorage:
                "Masthead couldn't reach its shared storage, so nothing was saved."
            }
        }
    }

    /// A note (`layout: micro`) from its text, kept as typed.
    static func note(text: String, tags: [String]? = nil, now: Date = .now) throws -> PendingCapture {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem.emptyNote }
        return PendingCapture(kind: .note, body: text, tags: cleanTags(tags), createdAt: now)
    }

    /// A link post (`layout: link_post`). Only http and https URLs with a host are accepted.
    static func linkPost(
        url: URL, title: String? = nil, commentary: String? = nil, tags: [String]? = nil, now: Date = .now
    ) throws -> PendingCapture {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty
        else { throw Problem.invalidURL(url.absoluteString) }
        return PendingCapture(
            kind: .linkPost,
            title: title.flatMap(nonEmpty),
            linkURL: url.absoluteString,
            body: commentary ?? "",
            tags: cleanTags(tags),
            createdAt: now
        )
    }

    /// What the intent reports back: a link post's title (or its site), or a note's opening words.
    static func summary(of capture: PendingCapture, limit: Int = 40) -> String {
        if capture.kind != .note, let title = capture.title.flatMap(nonEmpty) { return title }
        if capture.kind == .linkPost, let link = capture.linkURL, let host = URL(string: link)?.host() {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        let firstLine = capture.body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        guard firstLine.count > limit else { return firstLine }
        // Cut at a word boundary when there's one in the second half.
        let cut = firstLine.prefix(limit)
        if let space = cut.lastIndex(where: \.isWhitespace), cut.distance(from: cut.startIndex, to: space) > limit / 2 {
            return cut[..<space].trimmingCharacters(in: .whitespaces) + "…"
        }
        return cut.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Tags as typed, but one entry may hold several separated by commas ("apple, swift"), as
    /// Siri dictation tends to give. The app lowercases them and drops spaces on import.
    static func cleanTags(_ tags: [String]?) -> [String] {
        (tags ?? []).flatMap { $0.split(separator: ",") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
