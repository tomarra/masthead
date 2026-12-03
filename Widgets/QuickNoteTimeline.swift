import CaptureKit
import Foundation
import WidgetKit

/// The quick-note widget's one entry. It shows only buttons, so it never changes: no network, no
/// credentials, nothing read from the App Group.
struct QuickNoteEntry: TimelineEntry {
    let date: Date
}

struct QuickNoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickNoteEntry {
        QuickNoteEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (QuickNoteEntry) -> Void) {
        completion(Self.entry())
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<QuickNoteEntry>) -> Void) {
        completion(Self.timeline())
    }

    /// One entry that never needs reloading.
    static func timeline(now: Date = .now) -> Timeline<QuickNoteEntry> {
        Timeline(entries: [entry(now: now)], policy: .never)
    }

    static func entry(now: Date = .now) -> QuickNoteEntry {
        QuickNoteEntry(date: now)
    }
}

/// What the widget's and control's buttons open. Each is a `masthead://new/…` link the app turns
/// into a blank draft (`Drafts.open(_:)`).
enum QuickAction: CaseIterable, Identifiable {
    case note, post, link

    var id: Self { self }

    var link: MastheadLink {
        switch self {
        case .note: .new(.note)
        case .post: .new(.post)
        case .link: .new(.linkPost)
        }
    }

    var url: URL { link.url }

    var title: String {
        switch self {
        case .note: "New Note"
        case .post: "New Post"
        case .link: "New Link"
        }
    }

    var shortTitle: String {
        switch self {
        case .note: "Note"
        case .post: "Post"
        case .link: "Link"
        }
    }

    var systemImage: String {
        switch self {
        case .note: "square.and.pencil"
        case .post: "doc.richtext"
        case .link: "link"
        }
    }
}
