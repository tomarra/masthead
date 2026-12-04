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
        let store = DraftStore(directory: folder)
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
}
