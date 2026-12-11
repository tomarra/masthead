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
        TextViewRepresentable(text: text, onChange: nil, fontSize: fontSize, proxy: nil, flagged: [])
    }
}

/// Inserts text at an editor's cursor as if typed, so it joins the undo stack. Hold one in `@State`
/// and pass it to `MarkdownEditor`.
@MainActor
public final class MarkdownEditorProxy {
    #if os(macOS)
    weak var textView: NSTextView?
    #else
    weak var textView: UITextView?
    #endif

    public init() {}

    /// Inserts a block (an image, say) as its own paragraph at the cursor, replacing any selection,
    /// adding only the blank lines it needs. A cursor in the front matter (or never placed) means the end.
    /// Returns false when no editor is on screen; use `appendingBlock` on the text then.
    @discardableResult
    public func insertBlock(_ block: String) -> Bool {
        guard let textView, textView.window != nil else { return false }
        #if os(macOS)
        let text = textView.string as NSString
        let range = Self.insertionRange(textView.selectedRange(), in: text)
        let insertion = Self.padded(block, before: text.substring(to: range.location), after: text.substring(from: NSMaxRange(range)))
        textView.insertText(insertion, replacementRange: range)
        return true
        #else
        let text = (textView.text ?? "") as NSString
        let range = Self.insertionRange(textView.selectedRange, in: text)
        let insertion = Self.padded(block, before: text.substring(to: range.location), after: text.substring(from: NSMaxRange(range)))
        guard let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
              let end = textView.position(from: start, offset: range.length),
              let textRange = textView.textRange(from: start, to: end) else { return false }
        textView.replace(textRange, withText: insertion)
        textView.delegate?.textViewDidChange?(textView)
        return true
        #endif
    }

    /// Puts the cursor in the editor, as when a new note opens. Returns false when no editor is on screen.
    @discardableResult
    public func focus() -> Bool {
        guard let textView, textView.window != nil else { return false }
        #if os(macOS)
        return textView.window?.makeFirstResponder(textView) ?? false
        #else
        return textView.becomeFirstResponder()
        #endif
    }

    /// Selects the first whole-word `word` in the body and scrolls to it, for "Fix in editor".
    @discardableResult
    public func select(word: String) -> Bool {
        guard let textView else { return false }
        #if os(macOS)
        let text = textView.string as NSString
        #else
        let text = (textView.text ?? "") as NSString
        #endif
        let ranges = MarkdownStyler.wordRanges(of: word, in: text)
        let body = Self.bodyStart(in: text)
        guard let range = ranges.first(where: { $0.location >= body }) ?? ranges.first else { return false }
        #if os(macOS)
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        #else
        textView.becomeFirstResponder()
        textView.selectedRange = range
        textView.scrollRangeToVisible(range)
        #endif
        return true
    }

    // MARK: Formatting

    /// True when an editable editor is on screen to format.
    public var canEdit: Bool { textView?.window != nil && isEditable }

    /// ⌘B, ⌘I and the like: wraps the selection, or unwraps it.
    public func toggle(_ style: MarkdownFormatting.Inline) {
        perform { MarkdownFormatting.toggle(style, in: $0, selection: $1) }
    }

    /// ⌘K: a link around the selection, to the web address on the clipboard (Mac) or one to type.
    public func link() {
        let url = Self.clipboardURL()
        perform { MarkdownFormatting.link(in: $0, selection: $1, url: url) }
    }

    /// Heading 1–6 on the selected lines, or body text for 0.
    public func heading(_ level: Int) {
        perform { MarkdownFormatting.heading(level, in: $0, selection: $1) }
    }

    /// A bulleted or numbered list, or a quote, on the selected lines.
    public func toggle(_ prefix: MarkdownFormatting.LinePrefix) {
        perform { MarkdownFormatting.toggle(prefix, in: $0, selection: $1) }
    }

    /// Insert › Divider.
    public func insertDivider() {
        perform(insert: true) { MarkdownFormatting.insertBlock(MarkdownFormatting.divider, in: $0, selection: $1) }
    }

    /// Insert › Pull Quote: the selection as a pull quote, or a placeholder to type over.
    public func insertPullQuote() {
        perform(insert: true) { MarkdownFormatting.pullQuote(in: $0, selection: $1) }
    }

    private var isEditable: Bool {
        textView?.isEditable ?? false
    }

    /// True when the text has the keyboard focus, so ⌘B typed in an inspector field doesn't format the text.
    private var hasFocus: Bool {
        #if os(macOS)
        textView?.window?.firstResponder === textView
        #else
        textView?.isFirstResponder ?? false
        #endif
    }

    /// Runs a formatting edit on the text and selection, as one undoable step. Not in the front matter.
    /// Inserts (a divider, a pull quote) work without focus too, at the last cursor position.
    private func perform(insert: Bool = false, _ edit: (NSString, NSRange) -> TextEdit) {
        guard let textView, canEdit, insert || hasFocus else { return }
        #if os(macOS)
        let text = textView.string as NSString
        var selection = textView.selectedRange()
        #else
        let text = (textView.text ?? "") as NSString
        var selection = textView.selectedRange
        #endif
        // A block goes at the end when the cursor's in the front matter or was never placed.
        if insert { selection = Self.insertionRange(selection, in: text) }
        guard selection.location >= Self.bodyStart(in: text), NSMaxRange(selection) <= text.length else { return }
        TextEditing.apply(edit(text, selection), to: textView)
        if insert { focus() }
    }

    static func clipboardURL() -> String? {
        #if os(macOS)
        return NSPasteboard.general.string(forType: .string).flatMap(MarkdownFormatting.webURL(in:))?.absoluteString
        #else
        // Reading the clipboard on iOS asks for permission; type the address instead.
        return nil
        #endif
    }

    /// The text with the block added as a paragraph at the end.
    nonisolated public static func appendingBlock(_ block: String, to text: String) -> String {
        text + padded(block, before: text, after: "")
    }

    /// The selection, or the end of the text when the selection starts inside the front matter.
    nonisolated static func insertionRange(_ selection: NSRange, in text: NSString) -> NSRange {
        let end = NSRange(location: text.length, length: 0)
        guard NSMaxRange(selection) <= text.length else { return end }
        return selection.location < bodyStart(in: text) ? end : selection
    }

    /// Whether typing may change `range` while Write mode hides the front matter: only in the body. A
    /// Backspace at the start of the body would otherwise delete the newline after the closing `---`
    /// and break the file. Unclosed front matter isn't hidden, so anything goes there.
    nonisolated static func isTypingAllowed(in range: NSRange, of text: NSString) -> Bool {
        let body = bodyStart(in: text)
        guard body < text.length || text.hasSuffix("\n---\n") || text.hasSuffix("\n---\r\n") else { return true }
        return range.location >= body
    }

    /// Where the body begins: after the closing `---` line, 0 without front matter, the end when unclosed.
    nonisolated static func bodyStart(in text: NSString) -> Int {
        let openLength: Int
        if text.hasPrefix("---\r\n") { openLength = 5 }
        else if text.hasPrefix("---\n") { openLength = 4 }
        else { return 0 }

        var location = openLength
        while location < text.length {
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            let line = text.substring(with: lineRange)
            if line == "---\n" || line == "---\r\n" { return NSMaxRange(lineRange) }
            if line == "---" { return text.length }
            location = NSMaxRange(lineRange)
        }
        return text.length
    }

    /// The block with the newlines that put it on its own paragraph between `before` and `after`.
    nonisolated static func padded(_ block: String, before: String, after: String) -> String {
        let prefix = before.isEmpty || before.hasSuffix("\n\n") ? "" : before.hasSuffix("\n") ? "\n" : "\n\n"
        let suffix = after.hasPrefix("\n\n") ? "" : after.hasPrefix("\n") || after.isEmpty ? "\n" : "\n\n"
        return prefix + block + suffix
    }
}

/// The editor, in Write or Markdown mode. The binding holds the file's exact characters: the view only
/// styles them, and smart quotes, smart dashes and other substitutions are off so typing never changes
/// what's stored. Both modes edit the same text, so switching keeps the cursor where it was.
public struct MarkdownEditor: View {
    @Binding var text: String
    let fontSize: CGFloat
    let mode: EditorMode
    let proxy: MarkdownEditorProxy?
    let flaggedWords: Set<String>
    let behavior: EditorBehavior

    /// - Parameters:
    ///   - flaggedWords: get a red squiggle wherever they appear as whole words: cspell's findings from CI.
    ///   - imageIntake: takes images dropped on or pasted into the text, instead of inserting their paths.
    ///   - pasteURL: sees a pasted web address first; return true to take it (a new link post's link).
    ///     Otherwise it pastes as text, or as a link around selected text.
    ///   - insertImage: the iPhone keyboard bar's image button.
    ///   - resolveImage: a filename in `images/posts/` as a local file or web address, for Write mode's cards.
    ///   - knownWords: words the system spell checker accepts, such as the site's cspell list.
    public init(text: Binding<String>, fontSize: CGFloat = 14, mode: EditorMode = .markdown, proxy: MarkdownEditorProxy? = nil,
                flaggedWords: Set<String> = [], imageIntake: ImageIntake? = nil, pasteURL: ((URL) -> Bool)? = nil,
                insertImage: (() -> Void)? = nil, resolveImage: ((String) -> URL?)? = nil, knownWords: Set<String> = []) {
        _text = text
        self.fontSize = fontSize
        self.mode = mode
        self.proxy = proxy
        self.flaggedWords = flaggedWords
        behavior = EditorBehavior(imageIntake: imageIntake, pasteURL: pasteURL, insertImage: insertImage, resolveImage: resolveImage,
                                  knownWords: knownWords)
    }

    public var body: some View {
        TextViewRepresentable(text: text, onChange: { text = $0 }, fontSize: fontSize, mode: mode, proxy: proxy,
                              flagged: flaggedWords, behavior: behavior)
    }
}

extension MarkdownStyler {
    /// Where `word` appears as a whole word (not inside a longer one), case-sensitive like cspell's report.
    public static func wordRanges(of word: String, in text: NSString) -> [NSRange] {
        guard !word.isEmpty else { return [] }
        var ranges: [NSRange] = []
        var search = NSRange(location: 0, length: text.length)
        let letters = CharacterSet.alphanumerics
        while true {
            let found = text.range(of: word, options: [], range: search)
            guard found.location != NSNotFound else { break }
            let before = found.location > 0 ? text.character(at: found.location - 1) : nil
            let after = NSMaxRange(found) < text.length ? text.character(at: NSMaxRange(found)) : nil
            let isWord = [before, after].allSatisfy { c in c.map { !(UnicodeScalar($0).map(letters.contains) ?? false) } ?? true }
            if isWord { ranges.append(found) }
            let next = NSMaxRange(found)
            search = NSRange(location: next, length: text.length - next)
        }
        return ranges
    }

    /// `wordRanges` limited to the words a reader sees: in the body, and not in a link or image
    /// destination, code, HTML, Liquid or a bare URL. Spelling's "Change to" edits only these, so a
    /// flagged word that's also in `link_url`, an image filename or a domain stays as it is.
    public static func proseWordRanges(of word: String, in text: NSString) -> [NSRange] {
        let bodyStart = MarkdownEditorProxy.bodyStart(in: text)
        let excluded: Set<MarkdownHighlighter.Kind> = [.frontMatter, .linkDestination, .code, .codeBlock, .html, .liquid]
        let blocked = MarkdownHighlighter.tokens(in: text as String).filter { excluded.contains($0.kind) }.map(\.range)
        return wordRanges(of: word, in: text).filter { range in
            range.location >= bodyStart
                && !blocked.contains { NSIntersectionRange($0, range).length > 0 }
                && !isInBareURL(range, in: text)
        }
    }

    /// Inside a run of text that looks like a URL or domain (`https://…`, `www.…`), up to spaces or
    /// the brackets and quotes around one.
    private static func isInBareURL(_ range: NSRange, in text: NSString) -> Bool {
        let spaces = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "()[]<>\"'`"))
        var start = range.location
        while start > 0, let c = UnicodeScalar(text.character(at: start - 1)), !spaces.contains(c) { start -= 1 }
        var end = NSMaxRange(range)
        while end < text.length, let c = UnicodeScalar(text.character(at: end)), !spaces.contains(c) { end += 1 }
        let chunk = text.substring(with: NSRange(location: start, length: end - start)).lowercased()
        return chunk.contains("://") || chunk.contains("www.")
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
    public static func apply(to text: NSMutableAttributedString, fontSize: CGFloat = 14, flagged: Set<String> = []) {
        apply(to: text, fontSize: fontSize, flagged: flagged, tokens: MarkdownHighlighter.tokens(in: text.string))
    }

    static func apply(to text: NSMutableAttributedString, fontSize: CGFloat, flagged: Set<String>, tokens: [MarkdownHighlighter.Token]) {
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
        for kind in order {
            for token in tokens where token.kind == kind && NSMaxRange(token.range) <= length {
                text.addAttributes(attributes(for: kind, size: fontSize), range: token.range)
            }
        }
        for word in flagged {
            for range in wordRanges(of: word, in: text.string as NSString) {
                text.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                    .underlineColor: PlatformColor.systemRed], range: range)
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

/// Keeps the platform text view and the SwiftUI string in step, and styles it for the current mode.
@MainActor
class TextViewCoordinator: NSObject {
    var onChange: ((String) -> Void)?
    var fontSize: CGFloat = 14
    var flagged: Set<String> = []
    var mode: EditorMode = .markdown
    /// The known words last handed to the spell checker; nil before the first.
    var knownWords: Set<String>?

    /// True while text from outside goes in, so the view's change callback doesn't echo it back.
    var isApplyingOutsideEdit = false
    /// True while attributes change, so a selection callback during it doesn't restyle again.
    var isRestyling = false
    /// Write mode's block with its markers showing: where the cursor is.
    private(set) var activeBlock: NSRange?
    /// Pictures for Write mode's image cards.
    nonisolated let cards = ImageCardLoader()
    private var tokenCache: (text: String, tokens: [MarkdownHighlighter.Token])?

    func tokens(for text: String) -> [MarkdownHighlighter.Token] {
        if let tokenCache, tokenCache.text == text { return tokenCache.tokens }
        let tokens = MarkdownHighlighter.tokens(in: text)
        tokenCache = (text, tokens)
        return tokens
    }

    var typingAttributes: [NSAttributedString.Key: Any] {
        mode == .write ? WriteStyler.baseAttributes(fontSize: fontSize) : MarkdownStyler.baseAttributes(fontSize: fontSize)
    }

    /// Restyles the whole text in place for the mode; the characters never change.
    func restyle(_ storage: NSMutableAttributedString, selection: NSRange) {
        isRestyling = true
        defer { isRestyling = false }
        let text = storage.string
        switch mode {
        case .markdown:
            activeBlock = nil
            MarkdownStyler.apply(to: storage, fontSize: fontSize, flagged: flagged, tokens: tokens(for: text))
        case .write:
            activeBlock = WriteStyler.activeBlock(for: selection, in: text as NSString)
            WriteStyler.apply(to: storage, tokens: tokens(for: text), fontSize: fontSize, flagged: flagged, active: activeBlock)
        }
    }

    /// In Write mode, a cursor moving to another block shows that block's markers and hides the last one's.
    func needsRestyle(forSelection selection: NSRange, in text: NSString) -> Bool {
        guard mode == .write, !isRestyling else { return false }
        return WriteStyler.activeBlock(for: selection, in: text) != activeBlock
    }

    /// Write mode hides the front matter, so typing never changes it. The inspector's edits (applied
    /// as outside edits), undo and redo still can.
    func allowsChange(in range: NSRange, of text: NSString, undoManager: UndoManager?) -> Bool {
        guard mode == .write, !isApplyingOutsideEdit,
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return true }
        return MarkdownEditorProxy.isTypingAllowed(in: range, of: text)
    }

    /// Write mode hides the front matter, so the cursor never goes into it.
    func allowedSelection(_ selection: NSRange, in text: NSString) -> NSRange {
        guard mode == .write else { return selection }
        let body = MarkdownEditorProxy.bodyStart(in: text)
        guard selection.location < body else { return selection }
        let end = max(body, NSMaxRange(selection))
        return NSRange(location: body, length: end - body)
    }
}

extension TextViewCoordinator: NSTextLayoutManagerDelegate {
    /// A line Write mode shows as a picture is drawn by an `ImageCardFragment`.
    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                                       in textElement: NSTextElement) -> NSTextLayoutFragment {
        if let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0,
           let card = paragraph.attributedString.attribute(.imageCard, at: 0, effectiveRange: nil) as? ImageCard {
            return ImageCardFragment(card: card, loader: cards, textElement: textElement, range: textElement.elementRange)
        }
        return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}

/// What the editor's text view does beyond plain editing, shared by the Mac and iOS views.
struct EditorBehavior {
    var imageIntake: ImageIntake?
    /// A pasted web address, offered to the app first (a new link post takes it as its link); false
    /// means it pastes as usual, or as a link around the selection.
    var pasteURL: ((URL) -> Bool)?
    /// The iPhone keyboard bar's image button.
    var insertImage: (() -> Void)?
    /// A filename in `images/posts/`, as a local file or web address, for Write mode's cards.
    var resolveImage: ((String) -> URL?)?
    /// Words the system spell checker accepts: the site's cspell list.
    var knownWords: Set<String> = []
}

#if os(macOS)
private struct TextViewRepresentable: NSViewRepresentable {
    let text: String
    let onChange: ((String) -> Void)?
    let fontSize: CGFloat
    var mode: EditorMode = .markdown
    let proxy: MarkdownEditorProxy?
    let flagged: Set<String>
    var behavior = EditorBehavior()

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        // What NSTextView.scrollableTextView() builds, with the subclass that takes images.
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        let textView = MarkdownNSTextView(usingTextLayoutManager: true)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        textView.registerImageDragTypes()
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
        // Edit › Find (⌘F, ⌘G, ⌘E) in the find bar above the text.
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.delegate = context.coordinator
        textView.textLayoutManager?.delegate = context.coordinator
        context.coordinator.cards.onLoad = { [weak textView] in
            guard let textView, let layout = textView.textLayoutManager else { return }
            layout.invalidateLayout(for: layout.documentRange)
            textView.needsDisplay = true
        }
        proxy?.textView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        proxy?.textView = scroll.documentView as? NSTextView
        let coordinator = context.coordinator
        coordinator.onChange = onChange
        coordinator.cards.resolve = behavior.resolveImage ?? { _ in nil }
        guard let textView = scroll.documentView as? MarkdownNSTextView, let storage = textView.textStorage else { return }
        textView.behavior = behavior
        textView.isEditable = onChange != nil
        if coordinator.knownWords != behavior.knownWords {
            coordinator.knownWords = behavior.knownWords
            KnownWords.apply(behavior.knownWords, to: textView)
        }
        // A new mode, font size (Settings) or flagged words restyle the text in place.
        if coordinator.flagged != flagged || coordinator.fontSize != fontSize || coordinator.mode != mode {
            coordinator.flagged = flagged
            coordinator.fontSize = fontSize
            coordinator.mode = mode
            if textView.string == text {
                let allowed = coordinator.allowedSelection(textView.selectedRange(), in: textView.string as NSString)
                if allowed != textView.selectedRange() { textView.setSelectedRange(allowed) }
                coordinator.restyle(storage, selection: textView.selectedRange())
                textView.typingAttributes = coordinator.typingAttributes
            }
        }
        guard textView.string != text else { return }
        coordinator.isApplyingOutsideEdit = true
        OutsideEdit.apply(text, to: textView)
        coordinator.isApplyingOutsideEdit = false
        coordinator.restyle(storage, selection: textView.selectedRange())
        textView.typingAttributes = coordinator.typingAttributes
    }

    final class Coordinator: TextViewCoordinator, NSTextViewDelegate {
        func textDidChange(_ notification: Notification) {
            guard !isApplyingOutsideEdit, let textView = notification.object as? NSTextView,
                  let storage = textView.textStorage else { return }
            // Restyling mid-composition (Japanese input, accents) would break the marked text.
            if !textView.hasMarkedText() {
                restyle(storage, selection: textView.selectedRange())
                textView.typingAttributes = typingAttributes
            }
            onChange?(textView.string)
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            allowsChange(in: range, of: textView.string as NSString, undoManager: textView.undoManager)
        }

        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
                      toCharacterRange new: NSRange) -> NSRange {
            allowedSelection(new, in: textView.string as NSString)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, let storage = textView.textStorage,
                  !textView.hasMarkedText(), !isApplyingOutsideEdit,
                  needsRestyle(forSelection: textView.selectedRange(), in: textView.string as NSString) else { return }
            restyle(storage, selection: textView.selectedRange())
            textView.typingAttributes = typingAttributes
        }
    }
}
#else
private struct TextViewRepresentable: UIViewRepresentable {
    let text: String
    let onChange: ((String) -> Void)?
    let fontSize: CGFloat
    var mode: EditorMode = .markdown
    let proxy: MarkdownEditorProxy?
    let flagged: Set<String>
    var behavior = EditorBehavior()

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = MarkdownUITextView(usingTextLayoutManager: true)
        view.behavior = behavior
        view.isEditable = onChange != nil
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.backgroundColor = .systemBackground
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        // Autocorrect helps typing prose on a touch keyboard; in Markdown it would "fix" syntax and URLs.
        view.autocorrectionType = Self.autocorrection(for: mode)
        view.dataDetectorTypes = []
        view.keyboardDismissMode = .interactive
        view.isFindInteractionEnabled = true
        view.delegate = context.coordinator
        view.textLayoutManager?.delegate = context.coordinator
        // iPhone: bold, italic, link, heading, list, quote and image above the keyboard.
        if onChange != nil, UIDevice.current.userInterfaceIdiom == .phone {
            view.inputAccessoryView = FormattingBar(textView: view)
        }
        context.coordinator.cards.onLoad = { [weak view] in
            guard let view, let layout = view.textLayoutManager else { return }
            layout.invalidateLayout(for: layout.documentRange)
            view.setNeedsDisplay()
            layout.textViewportLayoutController.layoutViewport()
        }
        proxy?.textView = view
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        guard let view = uiView as? MarkdownUITextView else { return }
        proxy?.textView = view
        let coordinator = context.coordinator
        coordinator.onChange = onChange
        coordinator.cards.resolve = behavior.resolveImage ?? { _ in nil }
        view.behavior = behavior
        view.isEditable = onChange != nil
        if coordinator.knownWords != behavior.knownWords, !behavior.knownWords.isEmpty {
            coordinator.knownWords = behavior.knownWords
            KnownWords.apply(behavior.knownWords)
        }
        if view.autocorrectionType != Self.autocorrection(for: mode) {
            view.autocorrectionType = Self.autocorrection(for: mode)
            // The keyboard picks the change up only when its input views reload.
            if view.isFirstResponder { view.reloadInputViews() }
        }
        if coordinator.flagged != flagged || coordinator.fontSize != fontSize || coordinator.mode != mode {
            coordinator.flagged = flagged
            coordinator.fontSize = fontSize
            coordinator.mode = mode
            if view.text == text {
                let selection = coordinator.allowedSelection(view.selectedRange, in: view.textStorage.string as NSString)
                coordinator.restyle(view.textStorage, selection: selection)
                view.selectedRange = selection
                view.typingAttributes = coordinator.typingAttributes
            }
        }
        guard view.text != text else { return }
        coordinator.isApplyingOutsideEdit = true
        OutsideEdit.apply(text, to: view)
        coordinator.isApplyingOutsideEdit = false
        let selection = view.selectedRange
        coordinator.restyle(view.textStorage, selection: selection)
        view.selectedRange = selection
        view.typingAttributes = coordinator.typingAttributes
    }

    /// On in Write mode, where the text is prose; off in Markdown mode. Smart quotes and dashes stay
    /// off in both, so the site's straight quotes are never swapped.
    static func autocorrection(for mode: EditorMode) -> UITextAutocorrectionType {
        mode == .write ? .yes : .no
    }

    final class Coordinator: TextViewCoordinator, UITextViewDelegate {
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText: String) -> Bool {
            allowsChange(in: range, of: view.textStorage.string as NSString, undoManager: view.undoManager)
        }

        func textViewDidChange(_ view: UITextView) {
            guard !isApplyingOutsideEdit else { return }
            if view.markedTextRange == nil {
                let selection = view.selectedRange
                restyle(view.textStorage, selection: selection)
                view.selectedRange = selection
                view.typingAttributes = typingAttributes
            }
            onChange?(view.text)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard !isApplyingOutsideEdit, !isRestyling, view.markedTextRange == nil else { return }
            let text = view.textStorage.string as NSString
            let allowed = allowedSelection(view.selectedRange, in: text)
            if allowed != view.selectedRange {
                view.selectedRange = allowed
                return
            }
            guard needsRestyle(forSelection: allowed, in: text) else { return }
            restyle(view.textStorage, selection: allowed)
            view.selectedRange = allowed
            view.typingAttributes = typingAttributes
        }
    }
}
#endif
