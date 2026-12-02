import GitHubKit
import SwiftUI

struct SignInView: View {
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var token = ""
    @FocusState private var tokenFocused: Bool

    /// Opens GitHub's fine-grained token form prefilled with the repo and the permissions the app needs.
    static let newTokenURL: URL = {
        var components = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")!
        components.queryItems = [
            URLQueryItem(name: "name", value: "Masthead"),
            URLQueryItem(name: "description", value: "Masthead app: posts and site changes through pull requests"),
            URLQueryItem(name: "target_name", value: Repository.site.owner),
            URLQueryItem(name: "expires_in", value: "365"),
            URLQueryItem(name: "contents", value: "write"),
            URLQueryItem(name: "pull_requests", value: "write"),
            URLQueryItem(name: "issues", value: "write"),
            URLQueryItem(name: "actions", value: "write"),
        ]
        return components.url!
    }()

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Masthead")
                        .font(.largeTitle.bold())
                    Text("Write and publish tomarra.com through pull requests. Sign in with a GitHub token that can reach \(Repository.site.nameWithOwner).")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            Section {
                Button("Create a token on GitHub", systemImage: "arrow.up.forward.square") {
                    openURL(Self.newTokenURL)
                }
                LabeledContent("Repository access", value: "Only \(Repository.site.name)")
                LabeledContent("Permissions", value: "Contents, Pull requests, Issues, Actions: read and write")
            } header: {
                Text("1. Make a fine-grained token")
            } footer: {
                Text("No Workflows permission: the app never edits the site's CI. Tokens last up to a year; Masthead warns two weeks before yours expires.")
            }

            Section {
                SecureField("github_pat_…", text: $token)
                    .focused($tokenFocused)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit(signIn)
                    .disabled(session.isWorking)

                if showsClassicTokenHint {
                    Label("This looks like a classic token. A fine-grained token limited to the site repo is safer.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if let problem = session.problem {
                    Label(problem, systemImage: "xmark.octagon")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("2. Paste it here")
            } footer: {
                Text("Stored in your Keychain and synced with iCloud Keychain, so you enter it once for all your devices.")
            }

            Section {
                Button(action: signIn) {
                    HStack {
                        Text("Sign In")
                        if session.isWorking {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(TokenFormat.trimmed(token).isEmpty || session.isWorking)
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .onAppear { tokenFocused = true }
    }

    private var showsClassicTokenHint: Bool {
        let trimmed = TokenFormat.trimmed(token)
        return trimmed.count > 10 && !TokenFormat.isFineGrained(trimmed)
    }

    private func signIn() {
        let pasted = token
        Task {
            await session.signIn(token: pasted)
            if case .signedIn = session.state { token = "" }
        }
    }
}

#Preview {
    SignInView()
        .environment(Session(store: InMemoryTokenStore()))
}
