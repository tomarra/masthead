import CaptureKit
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
    @State private var site: SiteMaintenance?
    /// A `masthead://` link waiting for the main view, such as one opened before sign-in finished.
    @State private var link: MastheadLink?

    var body: some View {
        content
            .onOpenURL { url in
                if let opened = MastheadLink(url: url) { link = opened }
            }
            // On the Mac, open links in the existing window instead of a new one.
            .handlesExternalEvents(preferring: [MastheadLink.scheme], allowing: ["*"])
    }

    @ViewBuilder
    private var content: some View {
        #if DEBUG
        if let demo = demoLibrary {
            MainView(library: demo, drafts: demoDrafts, site: demoSite, link: $link)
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
    @State private var demoSite = DemoMode.site()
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
                    site = nil
                }
        case .signedIn:
            Group {
                if let library, let drafts, let site {
                    MainView(library: library, drafts: drafts, site: site, link: $link)
                } else {
                    ProgressView()
                }
            }
            .task {
                if library == nil, let client = session.client() {
                    library = Library(source: client)
                    drafts = Drafts(remote: client, captures: .shared(), draftList: .shared())
                    site = SiteMaintenance(remote: client)
                }
            }
        }
    }
}
