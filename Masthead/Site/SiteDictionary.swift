import Foundation
import Observation
import SiteKit
import SyncEngine

/// The cspell word list as the site will have it once the chore PR merges, with what that PR changes.
@MainActor
@Observable
final class SiteDictionary {
    /// The words on the chore PR's branch, or on `main` when none is open, in file order.
    private(set) var words: [String] = []
    /// Lowercase words the chore PR adds, and ones it removes, compared with `main`.
    private(set) var added: Set<String> = []
    private(set) var removed: [String] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    var problem: String?
    var search = ""

    let maintenance: SiteMaintenance
    /// The `revision` the words were read at.
    private var loadedRevision = -1

    init(maintenance: SiteMaintenance) {
        self.maintenance = maintenance
    }

    var visibleWords: [String] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty ? words : words.filter { $0.lowercased().contains(query) }
    }

    var isWorking: Bool { maintenance.isWorking }

    /// Rereads the file from the chore PR (or `main`) and `main`, when an edit or merge happened since.
    func load(force: Bool = false) async {
        guard let chores = maintenance.chores, !isLoading, force || loadedRevision != maintenance.revision else { return }
        isLoading = true
        defer { isLoading = false }
        let revision = maintenance.revision
        do {
            let path = CSpellDictionary.path
            let open = try await chores.openPullRequest()
            let main = try await chores.readMain([path])[path]
            let branch = open == nil ? main : try await chores.read([path], pullRequest: open)[path]
            guard let branch else { throw CocoaError(.fileReadNoSuchFile) }
            let current = try CSpellDictionary(text: branch)
            let mainWords = try main.map { try CSpellDictionary(text: $0).words } ?? []
            let mainSet = Set(mainWords.map { $0.lowercased() })
            let currentSet = Set(current.words.map { $0.lowercased() })
            words = current.words
            added = currentSet.subtracting(mainSet)
            removed = mainWords.filter { !currentSet.contains($0.lowercased()) }
            hasLoaded = true
            loadedRevision = revision
            problem = nil
        } catch CocoaError.fileReadNoSuchFile {
            problem = "The site has no \(CSpellDictionary.path)."
        } catch {
            problem = SiteMaintenance.describe(error)
        }
    }

    /// Checks a typed word before anything is sent: nil when it can be added, else why not.
    func problem(adding input: String) -> String? {
        do {
            let word = try CSpellDictionary.normalized(input)
            if words.contains(where: { $0.lowercased() == word }) { return CSpellDictionary.Problem.alreadyThere(word).localizedDescription }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Adds a word to the chore PR. Returns whether it landed.
    @discardableResult
    func add(_ input: String) async -> Bool {
        let edit: SiteChores.Edit
        do {
            edit = try .addWord(input)
        } catch {
            problem = error.localizedDescription
            return false
        }
        return await run(edit)
    }

    func remove(_ word: String) async {
        await run(.removeWord(word))
    }

    func lowercase(_ word: String) async {
        await run(.lowercaseWord(word))
    }

    /// Puts back a word the chore PR removes (in lowercase).
    func restore(_ word: String) async {
        guard let edit = try? SiteChores.Edit.addWord(word) else { return }
        await run(edit)
    }

    @discardableResult
    private func run(_ edit: SiteChores.Edit) async -> Bool {
        let landed = await maintenance.apply(edit)
        problem = landed ? nil : maintenance.problem
        await load()
        return landed
    }
}
