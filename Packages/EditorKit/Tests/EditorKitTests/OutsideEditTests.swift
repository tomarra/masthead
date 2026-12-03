import Foundation
import Testing
@testable import EditorKit
#if os(macOS)
import AppKit
#endif

@Suite("Outside edits")
struct OutsideEditTests {
    static let post = "---\nlayout: post\ntitle: Old\n---\n\nRace morning.\n"

    @Test func changesOnlyWhatDiffers() {
        let new = Self.post.replacingOccurrences(of: "title: Old", with: "title: New Title")
        let edit = OutsideEdit.minimal(from: Self.post as NSString, to: new as NSString)
        #expect(edit.range == NSRange(location: 24, length: 3))
        #expect(edit.replacement == "New Title")
        #expect((Self.post as NSString).replacingCharacters(in: edit.range, with: edit.replacement) == new)
    }

    @Test func handlesInsertionsDeletionsAndNoChange() {
        for (old, new) in [("abc", "abXc"), ("abXc", "abc"), ("abc", "abc"), ("", "abc"), ("abc", ""), ("aaa", "aaaa")] {
            let edit = OutsideEdit.minimal(from: old as NSString, to: new as NSString)
            #expect((old as NSString).replacingCharacters(in: edit.range, with: edit.replacement) == new)
        }
    }

    @Test func neverSplitsComposedCharacters() {
        // The same leading surrogate: a naive diff would cut the emoji in half.
        let old = "tags: 🏊 run", new = "tags: 🏃 run"
        let edit = OutsideEdit.minimal(from: old as NSString, to: new as NSString)
        #expect(edit.replacement == "🏃")
        #expect((old as NSString).replacingCharacters(in: edit.range, with: edit.replacement) == new)

        let accent = OutsideEdit.minimal(from: "cafe" as NSString, to: "cafe\u{301}" as NSString)
        #expect(accent.range.location == 3)
        #expect(("cafe" as NSString).replacingCharacters(in: accent.range, with: accent.replacement) == "cafe\u{301}")
    }

    @Test func selectionFollowsTheEdit() {
        let edit = NSRange(location: 10, length: 3)
        // After the edit: shifted by the change in length.
        #expect(OutsideEdit.selection(NSRange(location: 40, length: 2), after: edit, replacementLength: 9) == NSRange(location: 46, length: 2))
        // Before it: untouched.
        #expect(OutsideEdit.selection(NSRange(location: 2, length: 5), after: edit, replacementLength: 9) == NSRange(location: 2, length: 5))
        // Inside it: just after the new text.
        #expect(OutsideEdit.selection(NSRange(location: 11, length: 0), after: edit, replacementLength: 9) == NSRange(location: 19, length: 0))
    }

    #if os(macOS)
    @MainActor
    @Test func inspectorChangeIsUndoableAndKeepsTypingUndoIntact() throws {
        let undo = UndoManager()
        undo.groupsByEvent = false
        let owner = UndoOwner(undo: undo)
        let textView = NSTextView()
        textView.allowsUndo = true
        textView.isEditable = true
        textView.delegate = owner
        textView.string = Self.post

        // Typing at the end of the body.
        let end = (Self.post as NSString).length - 1
        undo.beginUndoGrouping()
        textView.insertText(" Cold.", replacementRange: NSRange(location: end, length: 0))
        undo.endUndoGrouping()
        let typed = textView.string
        #expect(typed.hasSuffix("Race morning. Cold.\n"))

        // The inspector renames the post.
        let renamed = typed.replacingOccurrences(of: "title: Old", with: "title: A Much Longer Title")
        undo.beginUndoGrouping()
        OutsideEdit.apply(renamed, to: textView)
        undo.endUndoGrouping()
        #expect(textView.string == renamed)

        undo.undo()
        #expect(textView.string == typed)
        // The typing's undo still lands on " Cold.", although the title before it changed length twice.
        undo.undo()
        #expect(textView.string == Self.post)
        undo.redo()
        undo.redo()
        #expect(textView.string == renamed)
    }

    @MainActor
    @Test func keepsTheCursorOnItsWord() {
        let textView = NSTextView()
        textView.isEditable = true
        textView.string = Self.post
        let cursor = (Self.post as NSString).range(of: "morning").location
        textView.setSelectedRange(NSRange(location: cursor, length: 0))
        OutsideEdit.apply(Self.post.replacingOccurrences(of: "title: Old", with: "title: Longer"), to: textView)
        let moved = (textView.string as NSString).range(of: "morning").location
        #expect(textView.selectedRange() == NSRange(location: moved, length: 0))
    }
    #endif
}

#if os(macOS)
/// Gives a window-less text view an undo manager, as its window would.
@MainActor
private final class UndoOwner: NSObject, NSTextViewDelegate {
    let undo: UndoManager
    init(undo: UndoManager) { self.undo = undo }
    func undoManager(for view: NSTextView) -> UndoManager? { undo }
}
#endif
