import Foundation
import SiteKit

/// The post list's search and filters: type, tag, year and free text.
public struct PostFilter: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case all, posts, links, notes

        func matches(_ layout: PostLayout) -> Bool {
            switch self {
            case .all: true
            case .posts: layout == .post
            case .links: layout == .linkPost
            case .notes: layout == .micro
            }
        }
    }

    public var kind: Kind = .all
    public var tag: String?
    public var year: Int?
    public var search = ""

    public init(kind: Kind = .all, tag: String? = nil, year: Int? = nil, search: String = "") {
        self.kind = kind
        self.tag = tag
        self.year = year
        self.search = search
    }

    public var isActive: Bool { kind != .all || tag != nil || year != nil || !search.isEmpty }

    public func apply(to posts: [IndexedPost]) -> [IndexedPost] {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        return posts.filter { post in
            kind.matches(post.postLayout)
                && (tag.map { post.tags.contains($0) } ?? true)
                && (year.map { post.date.year == $0 } ?? true)
                && terms.allSatisfy { term in Self.haystack(post).localizedStandardContains(term) }
        }
    }

    private static func haystack(_ post: IndexedPost) -> String {
        [post.title, post.description, post.summary, post.slug, post.linkURL, post.tags.joined(separator: " ")]
            .compactMap { $0 }
            .joined(separator: "\n")
    }
}
