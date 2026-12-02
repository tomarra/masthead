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

    var body: some View {
        #if DEBUG
        if let demo = demoLibrary {
            MainView(library: demo)
        } else {
            signInFlow
        }
        #else
        signInFlow
        #endif
    }

    #if DEBUG
    @State private var demoLibrary = DemoMode.library()
    #endif

    @ViewBuilder
    private var signInFlow: some View {
        switch session.state {
        case .checking:
            ProgressView()
        case .signedOut:
            SignInView()
                .onAppear { library = nil }
        case .signedIn:
            Group {
                if let library {
                    MainView(library: library)
                } else {
                    ProgressView()
                }
            }
            .task {
                if library == nil, let client = session.client() {
                    library = Library(source: client)
                }
            }
        }
    }
}
