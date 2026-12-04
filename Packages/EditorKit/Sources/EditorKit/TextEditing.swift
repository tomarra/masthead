import Foundation

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Applies a `TextEdit` through the text view's own editing path, so it's one ⌘Z and the view's
/// change callback (restyle, the binding) runs as it does for typing.
@MainActor
enum TextEditing {
    #if os(macOS)
    static func apply(_ edit: TextEdit, to textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        storage.replaceCharacters(in: edit.range, with: edit.replacement)
        textView.didChangeText()
        textView.breakUndoCoalescing()
        textView.setSelectedRange(clamped(edit.selection, length: storage.length))
        textView.scrollRangeToVisible(textView.selectedRange())
    }
    #else
    static func apply(_ edit: TextEdit, to textView: UITextView) {
        guard let start = textView.position(from: textView.beginningOfDocument, offset: edit.range.location),
              let end = textView.position(from: start, offset: edit.range.length),
              let range = textView.textRange(from: start, to: end) else { return }
        textView.replace(range, withText: edit.replacement)
        textView.selectedRange = clamped(edit.selection, length: textView.textStorage.length)
        textView.delegate?.textViewDidChange?(textView)
        textView.scrollRangeToVisible(textView.selectedRange)
    }
    #endif

    nonisolated static func clamped(_ range: NSRange, length: Int) -> NSRange {
        let location = min(max(0, range.location), length)
        return NSRange(location: location, length: min(range.length, length - location))
    }

    /// A pasted web address over selected body text becomes `[text](url)`. Nil when it should paste as usual.
    nonisolated static func linkEdit(pasting string: String, over selection: NSRange, in text: NSString) -> TextEdit? {
        guard selection.length > 0, selection.location >= MarkdownEditorProxy.bodyStart(in: text),
              MarkdownFormatting.webURL(in: string) != nil,
              !text.substring(with: selection).contains("\n") else { return nil }
        return MarkdownFormatting.link(in: text, selection: selection, url: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

#if os(iOS)
/// The iPhone's keyboard bar: the Format menu's common commands, and Add Image.
final class FormattingBar: UIInputView {
    private weak var textView: UITextView?

    init(textView: UITextView) {
        self.textView = textView
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 44), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let toolbar = UIToolbar()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.setBackgroundImage(UIImage(), forToolbarPosition: .any, barMetrics: .default)
        toolbar.setShadowImage(UIImage(), forToolbarPosition: .any)
        addSubview(toolbar)
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: topAnchor),
            toolbar.bottomAnchor.constraint(equalTo: bottomAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 44),
        ])
        let headings = UIMenu(children: [
            UIAction(title: "Heading 1") { [weak self] _ in self?.run { MarkdownFormatting.heading(1, in: $0, selection: $1) } },
            UIAction(title: "Heading 2") { [weak self] _ in self?.run { MarkdownFormatting.heading(2, in: $0, selection: $1) } },
            UIAction(title: "Heading 3") { [weak self] _ in self?.run { MarkdownFormatting.heading(3, in: $0, selection: $1) } },
            UIAction(title: "Body") { [weak self] _ in self?.run { MarkdownFormatting.heading(0, in: $0, selection: $1) } },
        ])
        let lists = UIMenu(children: [
            UIAction(title: "Bulleted List", image: UIImage(systemName: "list.bullet")) { [weak self] _ in
                self?.run { MarkdownFormatting.toggle(.bullet, in: $0, selection: $1) }
            },
            UIAction(title: "Numbered List", image: UIImage(systemName: "list.number")) { [weak self] _ in
                self?.run { MarkdownFormatting.toggle(.numbered, in: $0, selection: $1) }
            },
            UIAction(title: "Pull Quote", image: UIImage(systemName: "text.quote")) { [weak self] _ in
                self?.run { MarkdownFormatting.pullQuote(in: $0, selection: $1) }
            },
            UIAction(title: "Divider", image: UIImage(systemName: "minus")) { [weak self] _ in
                self?.run { MarkdownFormatting.insertBlock(MarkdownFormatting.divider, in: $0, selection: $1) }
            },
        ])
        func button(_ symbol: String, _ label: String, _ action: @escaping (NSString, NSRange) -> TextEdit) -> UIBarButtonItem {
            let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak self] _ in self?.run(action) })
            item.accessibilityLabel = label
            return item
        }
        let heading = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), menu: headings)
        heading.accessibilityLabel = "Heading"
        let list = UIBarButtonItem(image: UIImage(systemName: "list.bullet"), menu: lists)
        list.accessibilityLabel = "Lists and Quotes"
        let image = UIBarButtonItem(image: UIImage(systemName: "photo.badge.plus"), primaryAction: UIAction { [weak self] _ in
            (self?.textView as? MarkdownUITextView)?.behavior.insertImage?()
        })
        image.accessibilityLabel = "Add Image"
        let done = UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), primaryAction: UIAction { [weak self] _ in
            self?.textView?.resignFirstResponder()
        })
        done.accessibilityLabel = "Hide Keyboard"
        toolbar.items = [
            button("bold", "Bold") { MarkdownFormatting.toggle(.bold, in: $0, selection: $1) },
            button("italic", "Italic") { MarkdownFormatting.toggle(.italic, in: $0, selection: $1) },
            button("link", "Link") { MarkdownFormatting.link(in: $0, selection: $1, url: nil) },
            heading, list, image, .flexibleSpace(), done,
        ]
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func run(_ edit: (NSString, NSRange) -> TextEdit) {
        guard let textView, textView.isEditable else { return }
        let text = textView.textStorage.string as NSString
        let selection = textView.selectedRange
        guard selection.location >= MarkdownEditorProxy.bodyStart(in: text) else { return }
        TextEditing.apply(edit(text, selection), to: textView)
    }
}
#endif
