import MediaKit
import SiteKit
import SwiftUI

/// Preferences shared by every platform, in `UserDefaults`.
enum Preferences {
    /// The editor's font size, in points.
    static let editorFontSizeKey = "editorFontSize"
    static let defaultEditorFontSize = 14.0
    /// The longest edge, in pixels, an added image is scaled down to.
    static let imageMaxLongEdgeKey = "imageMaxLongEdge"

    static var imageMaxLongEdge: Int {
        let stored = UserDefaults.standard.integer(forKey: imageMaxLongEdgeKey)
        return stored > 0 ? stored : ImagePipeline.defaultMaxLongEdge
    }
}

#if os(macOS)
/// Masthead › Settings… (⌘,): the account, the editor and images.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Account", systemImage: "person.crop.circle") { AccountSettings() }
            Tab("Editor", systemImage: "character.cursor.ibeam") { EditorSettings() }
            Tab("Images", systemImage: "photo") { ImageSettings() }
        }
        .frame(width: 460)
        .scenePadding()
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            if model.isDemo {
                Text("Demo mode: posts come from a folder and drafts sync to an in-memory GitHub.")
                    .foregroundStyle(.secondary)
            } else {
                account
            }
        }
    }

    @ViewBuilder
    private var account: some View {
        switch model.session.state {
        case .signedIn(let access):
            LabeledContent("Repository", value: "\(Site.owner)/\(Site.repo)")
            if let expiry = access?.tokenExpiresAt {
                LabeledContent("Token expires", value: expiry.formatted(date: .abbreviated, time: .omitted))
            }
            if let warning = model.session.expiryWarning {
                Text(warning).foregroundStyle(.orange)
            }
            HStack {
                Button("Manage Tokens on GitHub…") {
                    openURL(URL(string: "https://github.com/settings/personal-access-tokens")!)
                }
                Spacer()
                Button("Sign Out", role: .destructive) { model.session.signOut() }
            }
        case .signedOut:
            Text("Not signed in. Sign in from the main window.").foregroundStyle(.secondary)
        case .checking:
            ProgressView()
        }
    }
}

private struct EditorSettings: View {
    @AppStorage(Preferences.editorFontSizeKey) private var fontSize = Preferences.defaultEditorFontSize
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false

    var body: some View {
        Form {
            Picker("Font size", selection: $fontSize) {
                ForEach([12.0, 13, 14, 15, 16, 18, 20], id: \.self) { Text("\(Int($0)) pt").tag($0) }
            }
            Toggle("Show the preview beside the markdown when there's room", isOn: $showsPreviewBeside)
            Toggle("Preview at iPhone width", isOn: $phoneWidth)
        }
    }
}

private struct ImageSettings: View {
    @AppStorage(Preferences.imageMaxLongEdgeKey) private var maxLongEdge = ImagePipeline.defaultMaxLongEdge

    var body: some View {
        Form {
            Picker("Longest edge", selection: $maxLongEdge) {
                ForEach([1600, 2000, 2400, 3200], id: \.self) { Text("\($0) px").tag($0) }
            }
            Text("Added images are scaled down to this, converted to WebP (quality 82 for photos, 88 for screenshots), and stripped of location and camera data. Images shared from Photos use 2400 px.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
