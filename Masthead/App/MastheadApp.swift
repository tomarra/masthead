import GitHubKit
import SwiftUI

@main
struct MastheadApp: App {
    @State private var session = Session(store: KeychainTokenStore())

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .task { await session.restore() }
        }
    }
}

struct RootView: View {
    @Environment(Session.self) private var session
    /// One library per sign-in, so a new token never talks through the old client.
    @State private var library: Library?
    @State private var drafts: Drafts?

    var body: some View {
        #if DEBUG
        if let demo = demoLibrary {
            MainView(library: demo, drafts: demoDrafts)
        } else {
            signInFlow
        }
        #else
        signInFlow
        #endif
    }

    #if DEBUG
    @State private var demoLibrary = DemoMode.library()
    @State private var demoDrafts = DemoMode.drafts()
    #endif

    @ViewBuilder
    private var signInFlow: some View {
        switch session.state {
        case .checking:
            ProgressView()
        case .signedOut:
            SignInView()
                .onAppear {
                    library = nil
                    drafts = nil
                }
        case .signedIn:
            Group {
                if let library, let drafts {
                    MainView(library: library, drafts: drafts)
                } else {
                    ProgressView()
                }
            }
            .task {
                if library == nil, let client = session.client() {
                    library = Library(source: client)
                    drafts = Drafts(remote: client)
                }
            }
        }
    }
}
