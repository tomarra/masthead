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

/// Markdown mode: every character of the file, monospaced, with syntax coloring.
/// Read-only in M1; editing arrives with Write mode in M2.
public struct MarkdownTextView: View {
    let text: String
    let fontSize: CGFloat

    public init(text: String, fontSize: CGFloat = 14) {
        self.text = text
        self.fontSize = fontSize
    }

    public var body: some View {
        TextViewRepresentable(attributed: MarkdownStyler.style(text, fontSize: fontSize))
    }
}

/// Turns highlighter tokens into attributes. Colors are system colors, so they adapt to dark mode.
public enum MarkdownStyler {
    public static func style(_ text: String, fontSize: CGFloat = 14) -> NSAttributedString {
        let base = PlatformFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize * 0.35
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: base,
            .foregroundColor: PlatformColor.labelColorCompat,
            .paragraphStyle: paragraph,
        ])
        let length = result.length
        // Broad spans first, so narrower ones (syntax, keys) win where they overlap.
        let order: [MarkdownHighlighter.Kind] = [
            .frontMatter, .quote, .codeBlock, .html, .heading, .strong, .emphasis, .strikethrough,
            .link, .image, .code, .linkDestination, .listMarker, .thematicBreak, .frontMatterKey, .liquid, .syntax,
        ]
        let tokens = MarkdownHighlighter.tokens(in: text)
        for kind in order {
            for token in tokens where token.kind == kind && NSMaxRange(token.range) <= length {
                result.addAttributes(attributes(for: kind, size: fontSize), range: token.range)
            }
        }
        return result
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

#if os(macOS)
private struct TextViewRepresentable: NSViewRepresentable {
    let attributed: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 24, height: 20)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView,
              textView.textStorage?.isEqual(to: attributed) != true
        else { return }
        textView.textStorage?.setAttributedString(attributed)
    }
}
#else
private struct TextViewRepresentable: UIViewRepresentable {
    let attributed: NSAttributedString

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.backgroundColor = .systemBackground
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard !view.attributedText.isEqual(to: attributed) else { return }
        view.attributedText = attributed
    }
}
#endif
