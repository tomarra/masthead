import SiteKit
import SwiftUI
import SyncEngine

/// Site › Dictionary: the cspell word list, searchable, with add and remove. Edits go to the open chore
/// PR; on iPhone the PR's checks and merge open from the toolbar.
struct DictionaryView: View {
    @Bindable var dictionary: SiteDictionary
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var newWord = ""
    @State private var showsPullRequest = false
    /// The word the Delete key removes, on the Mac.
    @State private var selectedWord: String?
    @FocusState private var searchFocused: Bool
    @FocusState private var addFocused: Bool

    private var maintenance: SiteMaintenance { dictionary.maintenance }

    var body: some View {
        let words = dictionary.visibleWords
        wordList {
            Section {
                addRow
            } footer: {
                if let problem = addProblem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Words are saved in lowercase to \(CSpellDictionary.path).")
                }
            }

            Section {
                ForEach(words, id: \.self) { word in
                    WordRow(word: word, isAdded: dictionary.added.contains(word.lowercased()))
                        .tag(word)
                        .contextMenu { actions(for: word) }
                        #if os(iOS)
                        // A trackpad swipe isn't how the Mac removes things; the context menu and Delete are.
                        .swipeActions { actions(for: word) }
                        #endif
                }
            } header: {
                Text(dictionary.search.isEmpty ? "\(dictionary.words.count) words" : "\(words.count) of \(dictionary.words.count) words")
            }

            if !dictionary.removed.isEmpty, dictionary.search.isEmpty {
                Section("Removed in the pull request") {
                    ForEach(dictionary.removed, id: \.self) { word in
                        HStack {
                            Text(word).strikethrough().foregroundStyle(.secondary)
                            Spacer()
                            Button("Put Back") { Task { await dictionary.restore(word) } }
                                .buttonStyle(.borderless)
                                .disabled(dictionary.isWorking)
                        }
                    }
                }
            }
        }
        .overlay {
            if !dictionary.hasLoaded, dictionary.isLoading {
                ProgressView("Loading the dictionary…")
            } else if dictionary.hasLoaded, words.isEmpty, !dictionary.search.isEmpty {
                ContentUnavailableView.search(text: dictionary.search)
            }
        }
        .searchable(text: $dictionary.search, prompt: "Search words")
        .searchFocused($searchFocused)
        .focusedSceneValue(\.focusSearch, MenuAction { searchFocused = true })
        .refreshable {
            await maintenance.refresh()
            await dictionary.load(force: true)
        }
        .navigationTitle("Dictionary")
        .safeAreaInset(edge: .top, spacing: 0) {
            if let problem = dictionary.problem {
                Banner(text: problem, systemImage: "exclamationmark.triangle", tint: .red)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if Self.hasEditBar || maintenance.hasOpenPullRequest { bottomBar }
        }
        .toolbar {
            if sizeClass == .compact {
                ToolbarItem {
                    Button("Pull Request", systemImage: "arrow.triangle.pull") { showsPullRequest = true }
                        .badge(maintenance.hasOpenPullRequest ? 1 : 0)
                }
            }
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task {
                        await maintenance.refresh()
                        await dictionary.load(force: true)
                    }
                }
                .disabled(dictionary.isLoading)
                .help("Reload the word list and the pull request (⌘R)")
            }
        }
        .focusedSceneValue(\.refreshAction, dictionary.isLoading ? nil : MenuAction {
            Task {
                await maintenance.refresh()
                await dictionary.load(force: true)
            }
        })
        #if os(macOS)
        .onDeleteCommand {
            guard let word = selectedWord, !dictionary.isWorking else { return }
            Task { await dictionary.remove(word) }
        }
        #endif
        .sheet(isPresented: $showsPullRequest) {
            NavigationStack {
                ChorePullRequestView(maintenance: maintenance, addWord: { await dictionary.add($0) })
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsPullRequest = false }
                        }
                    }
            }
        }
        .task { await dictionary.load() }
        .onChange(of: maintenance.revision) { Task { await dictionary.load() } }
    }

    #if os(macOS)
    private static let hasEditBar = true
    #else
    private static let hasEditBar = false
    #endif

    private var bottomBar: some View {
        HStack(spacing: 8) {
            #if os(macOS)
            // The Mac's list editing control: − removes the selected word (as Delete does).
            Button("Remove Word", systemImage: "minus") {
                if let word = selectedWord { Task { await dictionary.remove(word) } }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(selectedWord == nil || dictionary.isWorking)
            .help("Remove the selected word")
            #endif
            if let pr = maintenance.pullRequest, maintenance.hasOpenPullRequest {
                Text("Changes go to \(pr.headRef) · #\(pr.number)")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    /// Selectable on the Mac, for the Delete key; on iPhone and iPad a tap does nothing, as before.
    @ViewBuilder
    private func wordList(@ViewBuilder _ content: () -> some View) -> some View {
        #if os(macOS)
        List(selection: $selectedWord, content: content)
        #else
        List(content: content)
        #endif
    }

    private var addProblem: String? {
        newWord.trimmingCharacters(in: .whitespaces).isEmpty ? nil : dictionary.problem(adding: newWord)
    }

    private var addRow: some View {
        HStack {
            TextField("Add a word", text: $newWord)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($addFocused)
                .onSubmit(add)
            Button("Add", systemImage: "plus.circle.fill", action: add)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty || addProblem != nil || dictionary.isWorking)
            if dictionary.isWorking { ProgressView().controlSize(.small) }
        }
    }

    private func add() {
        guard addProblem == nil, !dictionary.isWorking else { return }
        let word = newWord
        Task {
            if await dictionary.add(word) {
                newWord = ""
                addFocused = true
            }
        }
    }

    @ViewBuilder
    private func actions(for word: String) -> some View {
        if word != word.lowercased() {
            Button("Make Lowercase", systemImage: "textformat.abc") { Task { await dictionary.lowercase(word) } }
                .disabled(dictionary.isWorking)
        }
        Button("Remove", systemImage: "trash", role: .destructive) { Task { await dictionary.remove(word) } }
            .disabled(dictionary.isWorking)
    }
}

private struct WordRow: View {
    let word: String
    let isAdded: Bool

    var body: some View {
        HStack {
            Text(word)
            Spacer()
            if word != word.lowercased() {
                Tag(text: "Not lowercase", color: .orange)
            }
            if isAdded {
                Tag(text: "Added · in PR", color: .green)
            }
        }
    }
}

private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: .capsule)
    }
}
