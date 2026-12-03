import Foundation

/// The app's `masthead://` URLs, for widgets, controls and "Open in Masthead" in the extensions.
///
/// - `masthead://draft/<uuid>`: opens that draft, importing pending captures first, so a capture's
///   id works as soon as it's saved.
/// - `masthead://new/post`, `masthead://new/link`, `masthead://new/note`: a new blank draft.
public enum MastheadLink: Hashable, Sendable {
    case draft(UUID)
    case new(PendingCapture.Kind)

    public static let scheme = "masthead"

    public var url: URL {
        switch self {
        case .draft(let id): URL(string: "\(Self.scheme)://draft/\(id.uuidString)")!
        case .new(let kind): URL(string: "\(Self.scheme)://new/\(kind.linkName)")!
        }
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host()?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1 else { return nil }
        switch host {
        case "draft":
            guard let id = UUID(uuidString: parts[0]) else { return nil }
            self = .draft(id)
        case "new":
            guard let kind = PendingCapture.Kind.allCases.first(where: { $0.linkName == parts[0].lowercased() }) else { return nil }
            self = .new(kind)
        default:
            return nil
        }
    }
}

extension PendingCapture.Kind {
    var linkName: String {
        switch self {
        case .post: "post"
        case .linkPost: "link"
        case .note: "note"
        }
    }
}
