#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import EditorKit

@MainActor
@Suite("Images dropped or pasted into the editor")
struct ImageIntakeTests {
    func pasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("masthead-tests-\(UUID().uuidString)"))
        board.clearContents()
        return board
    }

    @Test func imageFilesAreTaken() {
        let board = pasteboard()
        let files = [URL(filePath: "/tmp/a.png"), URL(filePath: "/tmp/b.HEIC")]
        board.writeObjects(files as [NSURL])
        let found = MarkdownNSTextView.images(on: board)
        #expect(found.files == files)
        #expect(found.data.isEmpty)
    }

    @Test func otherFilesStayText() {
        let board = pasteboard()
        board.writeObjects([URL(filePath: "/tmp/a.png"), URL(filePath: "/tmp/notes.md")] as [NSURL])
        let found = MarkdownNSTextView.images(on: board)
        #expect(found.files.isEmpty && found.data.isEmpty)
    }

    @Test func screenshotDataIsTaken() {
        let board = pasteboard()
        board.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        #expect(MarkdownNSTextView.images(on: board).data.count == 1)
    }

    @Test func textWithAnImagePastesAsText() {
        let board = pasteboard()
        board.declareTypes([.string, .png], owner: nil)
        board.setString("Some words", forType: .string)
        board.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        let found = MarkdownNSTextView.images(on: board)
        #expect(found.files.isEmpty && found.data.isEmpty)
    }

    @Test func pasteHandsImagesToTheIntakeAndTextToTheView() {
        var taken: [Data] = []
        let textView = MarkdownNSTextView(usingTextLayoutManager: true)
        textView.isEditable = true
        textView.imageIntake = ImageIntake(files: { _ in }, data: { taken += $0 })
        let board = pasteboard()
        board.setData(Data([1, 2, 3]), forType: .png)
        textView.pasteSource = board
        textView.paste(nil)
        #expect(taken == [Data([1, 2, 3])])
        #expect(textView.string.isEmpty)
    }
}
#endif
