import CaptureKit
import Foundation
import SiteKit
import SyncEngine
import Testing
import WidgetKit
@testable import Masthead

/// The widget's timeline and links. `Widgets/QuickNoteTimeline.swift` is compiled into this target
/// too, since an app extension can't host tests.
@MainActor
@Suite("Quick-note widget")
struct QuickNoteWidgetTests {
    @Test("The timeline is one entry that never reloads, since the widget only shows buttons")
    func timeline() {
        let now = Date(timeIntervalSince1970: 1_796_329_920)
        let timeline = QuickNoteProvider.timeline(now: now)
        #expect(timeline.entries.map(\.date) == [now])
        #expect(timeline.policy == .never)
    }

    @Test("Each button opens the app's masthead://new link for its kind")
    func links() throws {
        #expect(QuickAction.note.url.absoluteString == "masthead://new/note")
        #expect(QuickAction.post.url.absoluteString == "masthead://new/post")
        #expect(QuickAction.link.url.absoluteString == "masthead://new/link")
        for action in QuickAction.allCases {
            #expect(MastheadLink(url: action.url) == action.link)
        }
    }

    @Test("The widget's note link starts a blank, selected note in the app")
    func opensBlankNote() throws {
        let (drafts, _, _, _) = CaptureImportTests.setup()
        drafts.open(try #require(MastheadLink(url: QuickAction.note.url)))
        let id = try #require(drafts.selection)
        let draft = try #require(drafts.draft(id))
        #expect(draft.layout == .micro)
        #expect(draft.post?.body == "\n")
    }
}
