import MediaKit
import SiteKit
import SwiftUI

/// Preferences shared by every platform, in `UserDefaults`, kept in step across devices by `PreferenceSync`.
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

/// Account, editor and image preferences on every platform.
struct SettingsView: View {
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    var body: some View {
        #if os(macOS)
        TabView {
            Tab("Account", systemImage: "person.crop.circle") { Form { AccountSettings() } }
            Tab("Editor", systemImage: "character.cursor.ibeam") { Form { EditorSettings() } }
            Tab("Images", systemImage: "photo") { Form { ImageSettings() } }
        }
        .frame(width: 460)
        .scenePadding()
        #else
        NavigationStack {
            Form {
                Section("Account") { AccountSettings() }
                Section("Editor") { EditorSettings() }
                Section("Images") { ImageSettings() }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #endif
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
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
            #if os(macOS)
            HStack {
                tokenButton
                Spacer()
                signOutButton
            }
            #else
            tokenButton
            signOutButton
            #endif
        case .signedOut:
            Text("Not signed in. Sign in from the main screen.").foregroundStyle(.secondary)
        case .checking:
            ProgressView()
        }
    }

    private var tokenButton: some View {
        Button("Manage Tokens on GitHub…") {
            openURL(URL(string: "https://github.com/settings/personal-access-tokens")!)
        }
    }

    private var signOutButton: some View {
        Button("Sign Out", role: .destructive) { model.session.signOut() }
    }
}

private struct EditorSettings: View {
    @AppStorage(Preferences.editorFontSizeKey) private var fontSize = Preferences.defaultEditorFontSize
    @AppStorage("showsPreviewBeside") private var showsPreviewBeside = true
    @AppStorage("previewPhoneWidth") private var phoneWidth = false
    @AppStorage("previewHomeCard") private var homeCard = false

    var body: some View {
        Group {
            Picker("Font size", selection: $fontSize) {
                ForEach([12.0, 13, 14, 15, 16, 18, 20], id: \.self) { Text("\(Int($0)) pt").tag($0) }
            }
            Toggle("Show the preview beside the markdown when there's room", isOn: $showsPreviewBeside)
            Toggle("Preview at iPhone width", isOn: $phoneWidth)
            Toggle("Preview as a home-page card", isOn: $homeCard)
            Text("Editor, preview and image settings sync to your other devices through iCloud.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ImageSettings: View {
    @AppStorage(Preferences.imageMaxLongEdgeKey) private var maxLongEdge = ImagePipeline.defaultMaxLongEdge

    var body: some View {
        Group {
            Picker("Longest edge", selection: $maxLongEdge) {
                ForEach([1600, 2000, 2400, 3200], id: \.self) { Text("\($0) px").tag($0) }
            }
            Text("Added images are scaled down to this, converted to WebP (quality 82 for photos, 88 for screenshots), and stripped of location and camera data. Images shared from Photos use this size too.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
