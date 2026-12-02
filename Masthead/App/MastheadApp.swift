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

    var body: some View {
        switch session.state {
        case .checking:
            ProgressView()
        case .signedOut:
            SignInView()
        case .signedIn(let access):
            SignedInView(access: access)
        }
    }
}
