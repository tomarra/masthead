import PreviewKit
import SiteKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Which half of the workspace shows when there's room for only one.
enum WorkspacePane: String, CaseIterable, Identifiable {
    case markdown = "Text"
    case preview = "Preview"
    var id: Self { self }
}

/// The text beside the preview when there's room, or one at a time with a picker. Shared by published
/// posts and drafts. A published post's toolbar adds `PreviewToggles`; drafts use View › Preview Beside Text.
struct PostWorkspace<Editor: View>: View {
    let styles: SiteStyles
    /// The file's text, for the preview.
    let text: String
    /// The repo path or filename, for the preview's date fallback.
    let filename: String
    /// A draft's images that aren't on the site yet, by filename.
    var localImages: [String: URL] = [:]
    @ViewBuilder let editor: () -> Editor

    @Environment(\.colorScheme) private var colorScheme
    @State private var pane: WorkspacePane = .markdown
    @State private var width: CGFloat = 0
    /// The preview's page, rendered off the main thread and trailing typing by a moment, so neither
    /// keystrokes nor resizing (the inspector opening) re-render the markdown.
    @State private var rendered: RenderedPreview?
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false
    @AppStorage("previewHomeCard") private var homeCard = false

    /// Side by side needs room for two readable columns; below this the panes switch with a picker.
    static var sideBySideMinWidth: CGFloat { 760 }

    private var showsSideBySide: Bool {
        showsPreviewBeside && width >= Self.sideBySideMinWidth
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            if !showsSideBySide {
                panePicker
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
            #endif
            // The editor and the preview keep their places in every layout, so crossing the side-by-side
            // width (the inspector opening, a rotation, a resize) or switching panes only moves them:
            // rebuilding the text view would lose its undo history, selection, scroll and focus, and
            // the web view would reload. One at a time, the other is hidden behind it.
            let layout = showsSideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(ZStackLayout())
            layout {
                editor()
                    .hiddenPane(!showsSideBySide && pane != .markdown)
                Divider()
                    .opacity(showsSideBySide ? 1 : 0)
                    .accessibilityHidden(true)
                preview
                    .hiddenPane(!showsSideBySide && pane != .preview)
            }
        }
        #if os(iOS)
        .onChange(of: pane) { _, pane in
            // The hidden editor would keep the keyboard up over the preview.
            if pane == .preview, !showsSideBySide {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: previewInput) {
            await render(previewInput)
        }
        // View › Show picks the pane from the menu bar while only one fits.
        .focusedSceneValue(\.workspacePane, showsSideBySide ? nil : $pane)
        #if os(macOS)
        // On the Mac the switch sits in the toolbar, like Xcode's editor modes, not above the text.
        // The item is always there and only its picker hides: `width` changes during layout (it starts
        // at 0, and the inspector or a resize crosses the threshold), and adding or removing a toolbar
        // item from inside a layout pass makes NSToolbar throw (_NSAppKitCrashPoint).
        .toolbar {
            ToolbarItem(placement: .principal) {
                panePicker
                    .opacity(showsSideBySide ? 0 : 1)
                    .disabled(showsSideBySide)
                    .accessibilityHidden(showsSideBySide)
            }
        }
        #endif
        #if DEBUG
        .onAppear { if DemoMode.startsOnPreview { pane = .preview } }
        #endif
    }

    private var panePicker: some View {
        Picker("View", selection: $pane) {
            ForEach(WorkspacePane.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        #if os(macOS)
        .fixedSize()
        #endif
    }

    private var previewInput: PreviewInput {
        PreviewInput(text: text, filename: filename, styles: styles, isDark: colorScheme == .dark, homeCard: homeCard)
    }

    private func render(_ input: PreviewInput) async {
        // Typing waits for a pause; a new post, theme or stylesheet shows right away.
        // So does the first text after an empty one (a published post still loading).
        if let rendered, !rendered.text.isEmpty, rendered.text != input.text { try? await Task.sleep(for: .milliseconds(400)) }
        guard !Task.isCancelled else { return }
        let html = await Task.detached(priority: .userInitiated) { input.document() }.value
        guard !Task.isCancelled else { return }
        rendered = RenderedPreview(text: input.text, html: html)
    }

    @ViewBuilder
    private var preview: some View {
        if let rendered {
            if let html = rendered.html {
                PreviewView(html: html, localImages: localImages)
                    .frame(maxWidth: phoneWidth ? 390 : .infinity)
                    .frame(maxWidth: .infinity)
                    .background(.background.secondary)
            } else {
                ContentUnavailableView("No Preview", systemImage: "eye.slash",
                                       description: Text("The front matter needs its opening and closing --- lines."))
            }
        } else {
            Color.clear.background(.background.secondary)
        }
    }
}

/// The preview's toggles, for the toolbar of whatever shows a `PostWorkspace`. View › Preview Beside
/// Text (⌥⌘P) and View › Preview at Phone Width do the same from the menu bar.
struct PreviewToggles: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false
    @AppStorage("previewHomeCard") private var homeCard = false

    var body: some View {
        // A Menu, not a ControlGroup: a ControlGroup of toggles in a customizable Mac toolbar
        // draws as an empty button.
        Menu {
            if sizeClass != .compact {
                Toggle(isOn: $showsPreviewBeside) {
                    Label("Preview Beside Text", systemImage: "rectangle.split.2x1")
                }
            }
            Toggle(isOn: $phoneWidth) {
                Label("Preview at Phone Width", systemImage: "iphone")
            }
            Toggle(isOn: $homeCard) {
                Label("Preview as Home-Page Card", systemImage: "rectangle.grid.1x2")
            }
        } label: {
            Label("Preview Options", systemImage: "eye")
        }
        .help("Preview options: beside the markdown (⌥⌘P), phone width, home-page card")
    }
}

/// What the preview's page is made from.
private struct PreviewInput: Equatable, Sendable {
    let text: String
    let filename: String
    let styles: SiteStyles
    let isDark: Bool
    /// The post as the home page lists it, to check how its excerpt reads.
    let homeCard: Bool

    /// The page's HTML, or nil when the text has no front matter.
    func document() -> String? {
        guard let post = try? Post(parsing: text) else { return nil }
        let page = PostPage(post: post, filename: filename)
        return homeCard ? page.homeCardDocument(styles: styles, appearance: isDark ? .dark : .light)
                        : page.document(styles: styles, appearance: isDark ? .dark : .light)
    }
}

private struct RenderedPreview {
    let text: String
    let html: String?
}

private extension View {
    /// Kept in the hierarchy but out of sight, out of reach and out of VoiceOver.
    func hiddenPane(_ hidden: Bool) -> some View {
        opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}
