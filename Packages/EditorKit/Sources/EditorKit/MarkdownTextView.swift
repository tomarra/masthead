import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

/// Markdown mode, read-only: every character of the file, monospaced, with syntax coloring.
public struct MarkdownTextView: View {
    let text: String
    let fontSize: CGFloat

    public init(text: String, fontSize: CGFloat = 14) {
        self.text = text
        self.fontSize = fontSize
    }

    public var body: some View {
        TextViewRepresentable(text: text, onChange: nil, fontSize: fontSize)
    }
}

/// Markdown mode, editable. The binding holds the file's exact characters: the view only colors them,
/// and smart quotes, smart dashes and other substitutions are off so typing never changes what's stored.
public struct MarkdownEditor: View {
    @Binding var text: String
    let fontSize: CGFloat

    public init(text: Binding<String>, fontSize: CGFloat = 14) {
        _text = text
        self.fontSize = fontSize
    }

    public var body: some View {
        TextViewRepresentable(text: text, onChange: { text = $0 }, fontSize: fontSize)
    }
}

/// Turns highlighter tokens into attributes. Colors are system colors, so they adapt to dark mode.
public enum MarkdownStyler {
    public static func style(_ text: String, fontSize: CGFloat = 14) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text)
        apply(to: result, fontSize: fontSize)
        return result
    }

    /// Restyles text in place, characters untouched. Used on every edit, so the cursor and undo stay put.
    public static func apply(to text: NSMutableAttributedString, fontSize: CGFloat = 14) {
        let length = text.length
        let whole = NSRange(location: 0, length: length)
        text.beginEditing()
        defer { text.endEditing() }
        text.setAttributes(baseAttributes(fontSize: fontSize), range: whole)
        // Broad spans first, so narrower ones (syntax, keys) win where they overlap.
        let order: [MarkdownHighlighter.Kind] = [
            .frontMatter, .quote, .codeBlock, .html, .heading, .strong, .emphasis, .strikethrough,
            .link, .image, .code, .linkDestination, .listMarker, .thematicBreak, .frontMatterKey, .liquid, .syntax,
        ]
        let tokens = MarkdownHighlighter.tokens(in: text.string)
        for kind in order {
            for token in tokens where token.kind == kind && NSMaxRange(token.range) <= length {
                text.addAttributes(attributes(for: kind, size: fontSize), range: token.range)
            }
        }
    }

    static func baseAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize * 0.35
        return [
            .font: PlatformFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: PlatformColor.labelColorCompat,
            .paragraphStyle: paragraph,
        ]
    }

    static func attributes(for kind: MarkdownHighlighter.Kind, size: CGFloat) -> [NSAttributedString.Key: Any] {
        let bold = PlatformFont.monospacedSystemFont(ofSize: size, weight: .bold)
        switch kind {
        case .frontMatter: return [.foregroundColor: PlatformColor.secondaryLabelColorCompat]
        case .frontMatterKey: return [.foregroundColor: PlatformColor.systemPurple]
        case .heading: return [.font: bold, .foregroundColor: PlatformColor.labelColorCompat]
        case .strong: return [.font: bold]
        case .emphasis: return [.font: italicMono(size)]
        case .strikethrough: return [.strikethroughStyle: NSUnderlineStyle.single.rawValue]
        case .link, .image: return [.foregroundColor: PlatformColor.systemBlue]
        case .linkDestination: return [.foregroundColor: PlatformColor.secondaryLabelColorCompat]
        case .code, .codeBlock: return [.foregroundColor: PlatformColor.systemPink]
        case .quote: return [.foregroundColor: PlatformColor.systemGreen]
        case .listMarker, .thematicBreak: return [.foregroundColor: PlatformColor.systemOrange]
        case .html: return [.foregroundColor: PlatformColor.systemTeal]
        case .liquid: return [.foregroundColor: PlatformColor.systemBrown]
        case .syntax: return [.foregroundColor: PlatformColor.tertiaryLabelColorCompat]
        }
    }

    static func italicMono(_ size: CGFloat) -> PlatformFont {
        let mono = PlatformFont.monospacedSystemFont(ofSize: size, weight: .regular)
        #if os(macOS)
        return NSFontManager.shared.convert(mono, toHaveTrait: .italicFontMask)
        #else
        return mono.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: size) } ?? mono
        #endif
    }
}

extension PlatformColor {
    #if os(macOS)
    static var labelColorCompat: NSColor { .labelColor }
    static var secondaryLabelColorCompat: NSColor { .secondaryLabelColor }
    static var tertiaryLabelColorCompat: NSColor { .tertiaryLabelColor }
    #else
    static var labelColorCompat: UIColor { .label }
    static var secondaryLabelColorCompat: UIColor { .secondaryLabel }
    static var tertiaryLabelColorCompat: UIColor { .tertiaryLabel }
    #endif
}

/// Keeps the platform text view and the SwiftUI string in step.
@MainActor
class TextViewCoordinator: NSObject {
    var onChange: ((String) -> Void)?
    var fontSize: CGFloat = 14

    /// Puts new text from outside (the inspector, a sync) into the view, keeping the selection where it can.
    func replace(_ storage: NSTextStorage, with text: String, selection: inout NSRange) {
        let length = (text as NSString).length
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        MarkdownStyler.apply(to: storage, fontSize: fontSize)
        selection = NSRange(location: min(selection.location, length), length: 0)
    }
}

#if os(macOS)
private struct TextViewRepresentable: NSViewRepresentable {
    let text: String
    let onChange: ((String) -> Void)?
    let fontSize: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.isEditable = onChange != nil
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.importsGraphics = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isContinuousSpellCheckingEnabled = onChange != nil
        textView.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.fontSize = fontSize
        guard let textView = scroll.documentView as? NSTextView, let storage = textView.textStorage else { return }
        textView.isEditable = onChange != nil
        guard textView.string != text else { return }
        var selection = textView.selectedRange()
        context.coordinator.replace(storage, with: text, selection: &selection)
        textView.setSelectedRange(selection)
        textView.typingAttributes = MarkdownStyler.baseAttributes(fontSize: fontSize)
    }

    final class Coordinator: TextViewCoordinator, NSTextViewDelegate {
        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, let storage = textView.textStorage else { return }
            // Restyling mid-composition (Japanese input, accents) would break the marked text.
            if !textView.hasMarkedText() {
                MarkdownStyler.apply(to: storage, fontSize: fontSize)
                textView.typingAttributes = MarkdownStyler.baseAttributes(fontSize: fontSize)
            }
            onChange?(textView.string)
        }
    }
}
#else
private struct TextViewRepresentable: UIViewRepresentable {
    let text: String
    let onChange: ((String) -> Void)?
    let fontSize: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = onChange != nil
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.backgroundColor = .systemBackground
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.dataDetectorTypes = []
        view.keyboardDismissMode = .interactive
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.fontSize = fontSize
        view.isEditable = onChange != nil
        guard view.text != text else { return }
        var selection = view.selectedRange
        context.coordinator.replace(view.textStorage, with: text, selection: &selection)
        view.selectedRange = selection
        view.typingAttributes = MarkdownStyler.baseAttributes(fontSize: fontSize)
    }

    final class Coordinator: TextViewCoordinator, UITextViewDelegate {
        func textViewDidChange(_ view: UITextView) {
            if view.markedTextRange == nil {
                let selection = view.selectedRange
                MarkdownStyler.apply(to: view.textStorage, fontSize: fontSize)
                view.selectedRange = selection
                view.typingAttributes = MarkdownStyler.baseAttributes(fontSize: fontSize)
            }
            onChange?(view.text)
        }
    }
}
#endif
