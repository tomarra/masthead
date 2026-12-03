import AppIntents
import SwiftUI
import WidgetKit

/// A Control Center (and Lock Screen, Action button) control that opens a blank note. It uses the
/// system's `OpenURLIntent`, so the extension owns it without any of the app's own intents.
struct NewNoteControl: ControlWidget {
    static let kind = "com.tomarra.masthead.new-note"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenURLIntent(QuickAction.note.url)) {
                Label(QuickAction.note.title, systemImage: QuickAction.note.systemImage)
            }
        }
        .displayName("New Note")
        .description("Start a new note in Masthead.")
    }
}
