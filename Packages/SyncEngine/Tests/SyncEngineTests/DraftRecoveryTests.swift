import Foundation
import Testing
@testable import SyncEngine

struct DraftRecoveryTests {
    @Test func preservesPreviousTextAndReportsCorruption() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DraftStore(directory: folder)
        var draft = Draft.new(layout: .post)
        let original = draft.text
        try store.save(draft)
        draft.text += "New writing"
        try store.save(draft)
        #expect(try store.revisions(for: draft.id).first?.text == original)
        let file = folder.appending(path: "\(draft.id.uuidString).json")
        try Data("broken".utf8).write(to: file)
        #expect(store.loadReport().unreadableFiles == [file.lastPathComponent])
        #expect(throws: (any Error).self) { try store.save(draft) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "broken")
        #expect(try store.revisions(for: draft.id).first?.text == original)
    }

    @Test func boundsHistoryWithoutRecordingStatusOnlyChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DraftStore(directory: folder, revisionInterval: 0)
        var draft = Draft.new(layout: .post)
        for index in 0..<55 {
            draft.text = "revision \(index)"
            try store.save(draft)
        }
        #expect(try store.revisions(for: draft.id).count == 50)
        draft.syncError = "offline"
        try store.save(draft)
        #expect(try store.revisions(for: draft.id).count == 50)
        #expect(store.loadAll().first?.text == "revision 54")
    }

    @Test("Typing keeps one revision per interval, not one per save")
    func throttlesRevisionsWhileTyping() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock(start: Date(timeIntervalSince1970: 1_796_245_200))
        let store = DraftStore(directory: folder, revisionInterval: 300, now: { clock.now })
        var draft = Draft.new(layout: .post)
        draft.text = "first words"
        try store.save(draft)
        // A minute of saves every half second: only the first change keeps a revision.
        for index in 0..<120 {
            clock.advance(0.5)
            draft.text = "typing \(index)"
            try store.save(draft)
        }
        #expect(try store.revisions(for: draft.id).map(\.text) == ["first words"])
        // Five minutes on, the next change keeps the text as it was then.
        clock.advance(300)
        draft.text = "later"
        try store.save(draft)
        #expect(try store.revisions(for: draft.id).map(\.text) == ["typing 119", "first words"])
    }

    @Test("Text replaced from outside the editor is always kept in history")
    func keepsRevisionForOutsideReplacement() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock(start: Date(timeIntervalSince1970: 1_796_245_200))
        let store = DraftStore(directory: folder, revisionInterval: 300, now: { clock.now })
        var draft = Draft.new(layout: .post)
        draft.text = "mine"
        try store.save(draft)
        draft.text = "mine, edited"
        try store.save(draft)
        clock.advance(1)
        draft.text = "theirs"
        try store.save(draft, keepingRevision: true)
        #expect(try store.revisions(for: draft.id).map(\.text) == ["mine, edited", "mine"])
    }

    @Test("Deleting a draft deletes its history too")
    func deleteRemovesHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DraftStore(directory: folder)
        var draft = Draft.new(layout: .post)
        try store.save(draft)
        draft.text += "More"
        try store.save(draft)
        #expect(try !store.revisions(for: draft.id).isEmpty)
        try store.delete(draft.id)
        #expect(try store.revisions(for: draft.id).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "History/\(draft.id.uuidString)").path()))
    }
}

/// A clock tests move by hand.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(start: Date) { current = start }
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}
