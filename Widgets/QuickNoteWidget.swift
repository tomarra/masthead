import SwiftUI
import WidgetKit

/// A button that opens a blank note. The medium size adds a new post and a new link post.
struct QuickNoteWidget: Widget {
    static let kind = "com.tomarra.masthead.quick-note"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: QuickNoteProvider()) { _ in
            QuickNoteView()
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Quick Note")
        .description("Start a new note in Masthead.")
        .supportedFamilies(Self.families)
    }

    static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium]
        #endif
    }
}

struct QuickNoteView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium:
            medium
        #if os(iOS)
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: QuickAction.note.systemImage)
                    .font(.title2)
                    .accessibilityLabel(QuickAction.note.title)
            }
            .widgetURL(QuickAction.note.url)
        case .accessoryRectangular:
            Label(QuickAction.note.title, systemImage: QuickAction.note.systemImage)
                .font(.headline)
                .widgetAccentable()
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetURL(QuickAction.note.url)
        case .accessoryInline:
            Label(QuickAction.note.title, systemImage: QuickAction.note.systemImage)
                .widgetURL(QuickAction.note.url)
        #endif
        default:
            small
        }
    }

    /// The whole widget is the button.
    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: QuickAction.note.systemImage)
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .widgetAccentable()
            Spacer(minLength: 0)
            Text(QuickAction.note.title)
                .font(.headline)
            Text("Masthead")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(QuickAction.note.url)
    }

    private var medium: some View {
        HStack(spacing: 10) {
            ForEach(QuickAction.allCases) { action in
                Link(destination: action.url) {
                    VStack(spacing: 8) {
                        Image(systemName: action.systemImage)
                            .font(.title)
                            .foregroundStyle(.tint)
                            .widgetAccentable()
                        Text(action.shortTitle)
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.fill.quaternary, in: .rect(cornerRadius: 14))
                }
                .accessibilityLabel(action.title)
            }
        }
        // A tap between the buttons still opens a note.
        .widgetURL(QuickAction.note.url)
    }
}

#Preview(as: .systemSmall) {
    QuickNoteWidget()
} timeline: {
    QuickNoteEntry(date: .now)
}

#Preview(as: .systemMedium) {
    QuickNoteWidget()
} timeline: {
    QuickNoteEntry(date: .now)
}
