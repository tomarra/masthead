import GitHubKit
import SiteKit
import SwiftUI

/// M0 placeholder for the main window: proves the token works by reading main's posts.
/// Replaced by the three-column editor in M1.
struct SignedInView: View {
    @Environment(Session.self) private var session
    let access: RepositoryAccess?

    @State private var postCount: Int?
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            Form {
                if let warning = session.expiryWarning {
                    Section {
                        Label(warning, systemImage: "clock.badge.exclamationmark")
                            .foregroundStyle(.orange)
                        Link("Renew it on GitHub", destination: URL(string: "https://github.com/settings/personal-access-tokens")!)
                    }
                }
                if let problem = session.problem {
                    Section { Label(problem, systemImage: "wifi.exclamationmark") }
                }

                Section("GitHub") {
                    LabeledContent("Repository", value: access?.nameWithOwner ?? Repository.site.nameWithOwner)
                    LabeledContent("Access", value: access.map { $0.canPush ? "Read and write" : "Read only" } ?? "Not checked")
                    if let expiry = access?.tokenExpiresAt {
                        LabeledContent("Token expires", value: expiry.formatted(date: .abbreviated, time: .omitted))
                    }
                }

                Section("Site") {
                    LabeledContent("Posts on \(Site.defaultBranch)") {
                        if let postCount {
                            Text(postCount, format: .number)
                        } else if let loadError {
                            Text(loadError).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                }

                Section {
                    Button("Sign Out", role: .destructive) { session.signOut() }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Masthead")
        }
        .task { await loadPosts() }
    }

    private func loadPosts() async {
        guard let client = session.client() else { return }
        do {
            let tree = try await client.tree(path: PostPath.directory)
            postCount = tree?.entries.filter { PostPath(path: $0.name) != nil }.count ?? 0
        } catch {
            loadError = Session.describe(error)
        }
    }
}
