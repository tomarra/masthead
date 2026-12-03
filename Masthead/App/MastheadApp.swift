import CaptureKit
import GitHubKit
import SwiftUI

@main
struct MastheadApp: App {
    @State private var model = AppModel(session: Session(store: KeychainTokenStore()))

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
        #else
        WindowGroup(id: AppScene.main) {
            root
        }
        .commands { MastheadCommands(model: model) }
        #endif
    }

    private var root: some View {
        RootView()
            .environment(model)
            .environment(model.session)
            .task { await model.session.restore() }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        content
            .onOpenURL { url in
                if let opened = MastheadLink(url: url) { model.link = opened }
            }
            // On the Mac, open links in the existing window instead of a new one.
            .handlesExternalEvents(preferring: [MastheadLink.scheme], allowing: ["*"])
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
