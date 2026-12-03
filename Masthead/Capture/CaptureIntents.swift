import AppIntents
import CaptureKit
import Foundation

// Shortcuts and Siri actions. Each one leaves a capture in the App Group container (CaptureKit),
// which the app turns into a draft on its usual import path: right away if it's running (saving
// posts `CaptureNotifications`), otherwise on its next launch or return to the foreground. No
// network here; the draft syncs to a branch and draft PR the usual way.

struct CreateNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Note"
    static let description = IntentDescription(
        "Saves text as a new note draft in Masthead. It syncs to a draft pull request the next time Masthead runs.",
        categoryName: "Capture"
    )

    @Parameter(title: "Text", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    @Parameter(title: "Tags", description: "Optional. Tags are lowercased and their spaces removed.")
    var tags: [String]?

    @Parameter(title: "Open Masthead", default: false)
    var openAfterwards: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create a note with \(\.$text)") {
            \.$tags
            \.$openAfterwards
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let capture = try IntentCapture.note(text: text, tags: tags)
        return try IntentCapture.save(capture, open: openAfterwards)
    }
}

struct CreateLinkPostIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Link Post"
    static let description = IntentDescription(
        "Saves a link with your commentary as a new link post draft in Masthead.",
        categoryName: "Capture"
    )

    @Parameter(title: "URL")
    var url: URL

    @Parameter(title: "Title", description: "Optional. You can add one in Masthead later.")
    var postTitle: String?

    @Parameter(title: "Commentary", inputOptions: String.IntentInputOptions(multiline: true))
    var commentary: String?

    @Parameter(title: "Tags", description: "Optional. Tags are lowercased and their spaces removed.")
    var tags: [String]?

    @Parameter(title: "Open Masthead", default: false)
    var openAfterwards: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create a link post for \(\.$url)") {
            \.$postTitle
            \.$commentary
            \.$tags
            \.$openAfterwards
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let capture = try IntentCapture.linkPost(url: url, title: postTitle, commentary: commentary, tags: tags)
        return try IntentCapture.save(capture, open: openAfterwards)
    }
}

/// Opens Masthead to a blank note, the same as the quick-note widget (`masthead://new/note`).
struct NewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New Note"
    static let description = IntentDescription("Opens Masthead to a blank note.", categoryName: "Capture")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(MastheadLink.new(.note).url))
    }
}

extension IntentCapture {
    /// Leaves the capture for the app and reports what was saved. Opening goes through
    /// `masthead://draft/<id>`, which imports pending captures before it selects the draft.
    static func save(_ capture: PendingCapture, open: Bool) throws
        -> some IntentResult & ReturnsValue<String> & ProvidesDialog
    {
        guard let store = CaptureStore.shared() else { throw Problem.noSharedStorage }
        try store.save(capture, images: [:])
        let summary = summary(of: capture)
        let kind = capture.kind == .note ? "note" : "link post"
        let dialog = IntentDialog("Saved the \(kind) “\(summary)” to Drafts.")
        if open {
            return .result(value: summary, opensIntent: OpenURLIntent(MastheadLink.draft(capture.id).url), dialog: dialog)
        }
        return .result(value: summary, dialog: dialog)
    }
}

struct MastheadShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateNoteIntent(),
            phrases: [
                "Create a note in \(.applicationName)",
                "Write a note in \(.applicationName)",
                "Jot a note in \(.applicationName)",
                "Save a note to \(.applicationName)",
            ],
            shortTitle: "Create Note",
            systemImageName: "note.text.badge.plus"
        )
        AppShortcut(
            intent: CreateLinkPostIntent(),
            phrases: [
                "Create a link post in \(.applicationName)",
                "Save a link to \(.applicationName)",
                "Share a link with \(.applicationName)",
            ],
            shortTitle: "Create Link Post",
            systemImageName: "link.badge.plus"
        )
        AppShortcut(
            intent: NewNoteIntent(),
            phrases: [
                "New note in \(.applicationName)",
                "Open a new note in \(.applicationName)",
                "Start a note in \(.applicationName)",
            ],
            shortTitle: "New Note",
            systemImageName: "square.and.pencil"
        )
    }
}
