import PreviewKit
import SiteKit
import SwiftUI

/// Markdown beside the preview when there's room, or one at a time with a picker, plus the
/// preview's toolbar toggles. Shared by published posts and drafts.
struct PostWorkspace<Editor: View>: View {
    let styles: SiteStyles
    /// The file's text, for the preview.
    let text: String
    /// The repo path or filename, for the preview's date fallback.
    let filename: String
    /// A draft's images that aren't on the site yet, by filename.
    var localImages: [String: URL] = [:]
    @ViewBuilder let editor: () -> Editor

    enum Pane: String, CaseIterable, Identifiable {
        case markdown = "Markdown"
        case preview = "Preview"
        var id: Self { self }
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @State private var pane: Pane = .markdown
    @State private var width: CGFloat = 0
    /// The text the preview shows, trailing typing by a moment so the page doesn't reload per keystroke.
    @State private var previewText: String?
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false

    /// Side by side needs room for two readable columns; below this the panes switch with a picker.
    static var sideBySideMinWidth: CGFloat { 760 }

    private var showsSideBySide: Bool {
        showsPreviewBeside && width >= Self.sideBySideMinWidth
    }

    var body: some View {
        Group {
            if showsSideBySide {
                HStack(spacing: 0) {
                    editor()
                    Divider()
                    preview
                }
            } else {
                VStack(spacing: 0) {
                    Picker("View", selection: $pane) {
                        ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    switch pane {
                    case .markdown: editor()
                    case .preview: preview
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: text) {
            if previewText != nil { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            previewText = text
        }
        .toolbar {
            ToolbarItemGroup {
                if sizeClass != .compact {
                    Toggle(isOn: $showsPreviewBeside) {
                        Label("Preview", systemImage: "rectangle.split.2x1")
                    }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .help("Show the preview beside the markdown when there's room (⌘⌥P)")
                }
                Toggle(isOn: $phoneWidth) {
                    Label("Phone Width", systemImage: "iphone")
                }
                .help("Preview at iPhone width")
            }
        }
        #if DEBUG
        .onAppear { if DemoMode.startsOnPreview { pane = .preview } }
        #endif
    }

    @ViewBuilder
    private var preview: some View {
        if let parsed = try? Post(parsing: previewText ?? text) {
            let html = PostPage(post: parsed, filename: filename)
                .document(styles: styles, appearance: colorScheme == .dark ? .dark : .light)
            PreviewView(html: html, localImages: localImages)
                .frame(maxWidth: phoneWidth ? 390 : .infinity)
                .frame(maxWidth: .infinity)
                .background(.background.secondary)
        } else {
            ContentUnavailableView("No Preview", systemImage: "eye.slash",
                                   description: Text("The front matter needs its opening and closing --- lines."))
        }
    }
}
