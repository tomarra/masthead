import Foundation

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Text that changed outside the editor (an inspector field, a sync) applied to the text view as the
/// smallest edit that gets there, through the view's own editing path. So ⌘Z undoes it like typing,
/// and the undo stack's earlier ranges still point at the right characters.
enum OutsideEdit {
    /// The range in `old` to replace, and what replaces it, to turn `old` into `new`. Never splits a
    /// composed character (an emoji, an accented letter).
    static func minimal(from old: NSString, to new: NSString) -> (range: NSRange, replacement: String) {
        let oldLength = old.length, newLength = new.length
        var prefix = 0
        let maxPrefix = min(oldLength, newLength)
        while prefix < maxPrefix, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        if prefix < oldLength, prefix > 0 { prefix = old.rangeOfComposedCharacterSequence(at: prefix).location }
        if prefix < newLength, prefix > 0 { prefix = min(prefix, new.rangeOfComposedCharacterSequence(at: prefix).location) }

        var suffix = 0
        let maxSuffix = min(oldLength, newLength) - prefix
        while suffix < maxSuffix, old.character(at: oldLength - 1 - suffix) == new.character(at: newLength - 1 - suffix) {
            suffix += 1
        }
        // Back off to the end of a composed character in both strings.
        while suffix > 0 {
            let oldStart = oldLength - suffix, newStart = newLength - suffix
            let oldAligned = oldStart >= oldLength || old.rangeOfComposedCharacterSequence(at: oldStart).location == oldStart
            let newAligned = newStart >= newLength || new.rangeOfComposedCharacterSequence(at: newStart).location == newStart
            if oldAligned && newAligned { break }
            suffix -= 1
        }

        let range = NSRange(location: prefix, length: oldLength - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: newLength - prefix - suffix))
        return (range, replacement)
    }

    /// Where the selection goes after `range` became `replacementLength` characters long: moved along
    /// when it's after the edit, untouched before it, and just after the new text when they overlap.
    static func selection(_ selection: NSRange, after range: NSRange, replacementLength: Int) -> NSRange {
        let delta = replacementLength - range.length
        if selection.location >= NSMaxRange(range), range.length > 0 || selection.location > range.location {
            return NSRange(location: selection.location + delta, length: selection.length)
        }
        if NSMaxRange(selection) <= range.location {
            return selection
        }
        return NSRange(location: range.location + replacementLength, length: 0)
    }

    #if os(macOS)
    /// Puts `text` into the view. Undoable when the view is editable; a read-only view just shows it.
    @MainActor
    static func apply(_ text: String, to textView: NSTextView) {
        guard let storage = textView.textStorage, storage.string != text else { return }
        let edit = minimal(from: storage.string as NSString, to: text as NSString)
        let selection = selection(textView.selectedRange(), after: edit.range, replacementLength: (edit.replacement as NSString).length)
        if textView.isEditable, textView.allowsUndo {
            // Keep the change out of the typing before it, so one ⌘Z undoes just this.
            textView.breakUndoCoalescing()
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
            storage.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            textView.breakUndoCoalescing()
        } else {
            storage.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        textView.setSelectedRange(NSRange(location: min(selection.location, storage.length),
                                          length: max(0, min(selection.length, storage.length - min(selection.location, storage.length)))))
    }
    #else
    /// Puts `text` into the view. Undoable when the view is editable; a read-only view just shows it.
    @MainActor
    static func apply(_ text: String, to view: UITextView) {
        let current = view.textStorage.string
        guard current != text else { return }
        let edit = minimal(from: current as NSString, to: text as NSString)
        let selection = selection(view.selectedRange, after: edit.range, replacementLength: (edit.replacement as NSString).length)
        if view.isEditable,
           let start = view.position(from: view.beginningOfDocument, offset: edit.range.location),
           let end = view.position(from: start, offset: edit.range.length),
           let textRange = view.textRange(from: start, to: end) {
            view.replace(textRange, withText: edit.replacement)
        } else {
            view.textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        let length = view.textStorage.length
        let location = min(selection.location, length)
        view.selectedRange = NSRange(location: location, length: max(0, min(selection.length, length - location)))
    }
    #endif
}
