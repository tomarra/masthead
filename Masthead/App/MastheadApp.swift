import CaptureKit
import GitHubKit
import SwiftUI
import SyncEngine

@main
struct MastheadApp: App {
    @State private var model = AppModel(session: Session(store: KeychainTokenStore()))
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #endif

    init() {
        // Editor, preview and image preferences follow the iCloud account across devices.
        PreferenceSync.shared.start()
    }

    var body: some Scene {
        #if os(macOS)
        // One main window, so ⌘N makes a post rather than a second window over the same drafts.
        Window("Masthead", id: AppScene.main) {
            root
        }
        .defaultSize(width: 1400, height: 900)
        // Always open at launch, even when restored state names no window of this scene.
        .defaultLaunchBehavior(.presented)
        .windowResizability(.contentMinSize)
        .commands { MastheadCommands(model: model) }

        // A draft in a window of its own: double-click it in Drafts, or File › Open in New Window.
        WindowGroup("Draft", id: AppScene.draft, for: Draft.ID.self) { $id in
            DraftWindow(id: id)
                .environment(model)
                .environment(model.session)
        }
        .defaultSize(width: 1100, height: 800)

        // Publish in a window beside the editor, so writing and fixing go on while the checks run.
        WindowGroup("Publish", id: AppScene.publish, for: Draft.ID.self) { $id in
            PublishWindow(id: id)
                .environment(model)
                .environment(model.session)
        }
        .defaultSize(width: 980, height: 720)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(model)
                .environment(model.session)
        }
        #else
        WindowGroup(id: AppScene.main) {
            root
        }
        .commands { MastheadCommands(model: model) }
        // Checks and deploys of published posts, while the app is in the background.
        .backgroundTask(.appRefresh(PublishNotifier.refreshTaskID)) {
            await model.refreshPublishingInBackground()
        }

        // iPad: a draft in a window of its own, beside the main one.
        WindowGroup("Draft", id: AppScene.draft, for: Draft.ID.self) { $id in
            DraftWindow(id: id)
                .environment(model)
                .environment(model.session)
        }
        #endif
    }

    private var root: some View {
        RootView()
            .environment(model)
            .environment(model.session)
            .task { await model.session.restore() }
            #if os(macOS)
            .onAppear { appDelegate.model = model }
            #endif
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        content
            .onOpenURL { url in
                if let opened = MastheadLink(url: url) { model.link = opened }
            }
            // On the Mac, open links in the existing window instead of a new one.
            .handlesExternalEvents(preferring: [MastheadLink.scheme], allowing: ["*"])
            #if os(macOS)
            // The Dock menu reopens this window if it was closed.
            .onAppear { model.openMainWindow = { openWindow(id: AppScene.main) } }
            #endif
    }

    @ViewBuilder
    private var content: some View {
        if model.isDemo, let workspace = model.workspace {
            MainView(workspace: workspace)
        } else {
            switch model.session.state {
            case .checking:
                ProgressView()
            case .signedOut:
                SignInView()
                    .onAppear { model.endWorkspace() }
            case .signedIn:
                Group {
                    if let workspace = model.workspace {
                        MainView(workspace: workspace)
                    } else {
                        ProgressView()
                    }
                }
                .task { model.startWorkspace() }
            }
        }
    }
}
