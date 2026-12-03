import Foundation

/// Something an extension captured for the app to turn into a local draft.
///
/// Extensions write one with `CaptureStore.save(_:images:)`; the app imports it into a draft with the
/// same id, so `MastheadLink.draft(capture.id)` opens the draft once the app has picked it up.
/// New fields must be optional so captures written by an older extension still decode.
public struct PendingCapture: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        /// A titled post (`layout: post`).
        case post
        /// A link post (`layout: link_post`) with `linkURL`.
        case linkPost = "link_post"
        /// A note (`layout: micro`): no title, its slug comes from the first words.
        case note
    }

    /// An image already in the site's form: WebP, downscaled, metadata stripped (MediaKit's
    /// `ImagePipeline`). The hand-off never stores anything else.
    public struct Image: Codable, Hashable, Sendable {
        /// A bare filename ending in `.webp`, unique within the capture. The app keeps it as the
        /// site filename when it's free, so the body may already reference
        /// `{{site.baseurl}}/images/posts/<filename>`.
        public var filename: String
        public var alt: String
        public var caption: String?

        public init(filename: String, alt: String = "", caption: String? = nil) {
            self.filename = filename
            self.alt = alt
            self.caption = caption
        }
    }

    public let id: UUID
    public var kind: Kind
    /// Ignored for a note.
    public var title: String?
    /// Only used for a link post.
    public var linkURL: String?
    /// Markdown, stored as typed. Images the body doesn't reference are added at its end.
    public var body: String
    /// Tags as typed; the app lowercases them and drops spaces.
    public var tags: [String]
    /// When it was captured: the draft's date, and a note's time-based slug when it has no words.
    public var createdAt: Date
    public var images: [Image]
    /// "Add to draft …": append the body and images to this existing local draft (an id from
    /// `DraftList`) instead of starting a new one. When that draft is gone, the app makes a new post.
    public var appendTo: UUID?

    public init(
        id: UUID = UUID(),
        kind: Kind,
        title: String? = nil,
        linkURL: String? = nil,
        body: String = "",
        tags: [String] = [],
        createdAt: Date = .now,
        images: [Image] = [],
        appendTo: UUID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.linkURL = linkURL
        self.body = body
        self.tags = tags
        self.createdAt = createdAt
        self.images = images
        self.appendTo = appendTo
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, linkURL = "link_url", body, tags, createdAt = "created_at", images, appendTo = "append_to"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        linkURL = try c.decodeIfPresent(String.self, forKey: .linkURL)
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        images = try c.decodeIfPresent([Image].self, forKey: .images) ?? []
        appendTo = try c.decodeIfPresent(UUID.self, forKey: .appendTo)
    }
}
