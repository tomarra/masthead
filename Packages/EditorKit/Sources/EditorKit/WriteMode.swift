import CoreText
import Foundation
import ImageIO

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The editor's two views of the same characters. Switching never changes the text, only how it looks.
public enum EditorMode: String, CaseIterable, Identifiable, Sendable {
    /// Styled: headings large, bold and italic styled, links tinted, markdown markers hidden except in
    /// the paragraph being edited, images as cards, front matter hidden (the inspector has it).
    case write
    /// Every character, monospaced, with syntax coloring. Front matter shows and can be edited.
    case markdown

    public var id: Self { self }
    public var title: String { self == .write ? "Write" : "Markdown" }
}

extension NSAttributedString.Key {
    /// On a line Write mode draws as a picture card instead of its (hidden) characters.
    static let imageCard = NSAttributedString.Key("MastheadImageCard")
}

/// The pictures one card shows: one image, or the two of an image pair.
final class ImageCard: NSObject {
    let filenames: [String]
    let alts: [String]

    init(filenames: [String], alts: [String]) {
        self.filenames = filenames
        self.alts = alts
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ImageCard else { return false }
        return filenames == other.filenames && alts == other.alts
    }

    override var hash: Int { filenames.hashValue }
}

/// Write mode's look, as attributes over the unchanged markdown.
///
/// Markers are hidden by making them tiny and clear rather than removing them, so the stored text, the
/// cursor offsets and undo are the same as in Markdown mode, and switching modes is instant.
enum WriteStyler {
    /// The block the cursor is in: the run of non-blank lines around the selection. Its markers show.
    static func activeBlock(for selection: NSRange, in text: NSString) -> NSRange? {
        guard selection.location <= text.length else { return nil }
        let body = MarkdownEditorProxy.bodyStart(in: text)
        guard NSMaxRange(selection) >= body else { return nil }
        var start = text.lineRange(for: NSRange(location: max(selection.location, body), length: 0)).location
        var end = NSMaxRange(text.lineRange(for: NSRange(location: min(NSMaxRange(selection), text.length), length: 0)))
        func isBlank(_ line: NSRange) -> Bool {
            text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // A cursor on a blank line is a block of its own.
        if isBlank(NSRange(location: start, length: end - start)), selection.length == 0 {
            return NSRange(location: start, length: end - start)
        }
        while start > body {
            let previous = text.lineRange(for: NSRange(location: start - 1, length: 0))
            if isBlank(previous) { break }
            start = previous.location
        }
        while end < text.length {
            let next = text.lineRange(for: NSRange(location: end, length: 0))
            if isBlank(next) { break }
            end = NSMaxRange(next)
        }
        return NSRange(location: start, length: end - start)
    }

    static let cardHeight: CGFloat = 230

    static func baseFont(_ size: CGFloat) -> PlatformFont { PlatformFont.systemFont(ofSize: size + 2) }

    static func baseAttributes(fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize * 0.45
        paragraph.paragraphSpacing = fontSize * 0.2
        return [.font: baseFont(fontSize), .foregroundColor: PlatformColor.labelColorCompat, .paragraphStyle: paragraph]
    }

    static func apply(to text: NSMutableAttributedString, tokens: [MarkdownHighlighter.Token], fontSize: CGFloat,
                      flagged: Set<String>, active: NSRange?) {
        let length = text.length
        let string = text.string as NSString
        let whole = NSRange(location: 0, length: length)
        text.beginEditing()
        defer { text.endEditing() }
        text.setAttributes(baseAttributes(fontSize: fontSize), range: whole)

        func isActive(_ range: NSRange) -> Bool {
            guard let active else { return false }
            return NSIntersectionRange(active, range).length > 0 || (range.length == 0 && NSLocationInRange(range.location, active))
                || (active.length == 0 && NSLocationInRange(active.location, range))
        }
        func valid(_ range: NSRange) -> Bool { NSMaxRange(range) <= length && range.length > 0 }

        for token in tokens where valid(token.range) {
            let r = token.range
            switch token.kind {
            case .frontMatter:
                // Through the newline after the closing ---, so no empty line is left at the top.
                let end = min(length, NSMaxRange(r) + 1)
                collapse(text, NSRange(location: r.location, length: end - r.location))
            case .heading:
                let level = MarkdownFormatting.headingLevel(of: string.substring(with: r))
                let scale: CGFloat = [1.7, 1.4, 1.2, 1.1, 1.05, 1][max(0, min(level, 6) - 1)]
                text.addAttribute(.font, value: PlatformFont.systemFont(ofSize: (fontSize + 2) * scale, weight: .bold), range: r)
            case .strong:
                addTraits(bold: true, italic: false, to: text, in: r)
            case .emphasis:
                addTraits(bold: false, italic: true, to: text, in: r)
            case .strikethrough:
                text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            case .link:
                text.addAttribute(.foregroundColor, value: PlatformColor.systemBlue, range: r)
            case .code:
                text.addAttributes([.font: PlatformFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
                                    .foregroundColor: PlatformColor.systemPink], range: r)
            case .codeBlock:
                text.addAttributes([.font: PlatformFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
                                    .foregroundColor: PlatformColor.secondaryLabelColorCompat], range: r)
            case .quote:
                addTraits(bold: false, italic: true, to: text, in: r)
                text.addAttribute(.foregroundColor, value: PlatformColor.secondaryLabelColorCompat, range: r)
            case .listMarker, .thematicBreak:
                text.addAttribute(.foregroundColor, value: PlatformColor.secondaryLabelColorCompat, range: r)
            case .html, .liquid:
                text.addAttributes([.font: PlatformFont.monospacedSystemFont(ofSize: fontSize - 1, weight: .regular),
                                    .foregroundColor: PlatformColor.secondaryLabelColorCompat], range: r)
            case .image, .frontMatterKey, .linkDestination, .syntax:
                break
            }
        }

        // Markers: hidden outside the active block, dimmed inside it.
        for token in tokens where valid(token.range) {
            switch token.kind {
            case .syntax:
                if isActive(token.range) { dim(text, token.range) } else { hide(text, token.range) }
            case .linkDestination:
                // `](url)`: the `]` sits just before the destination token's `(`.
                let r = NSRange(location: max(0, token.range.location - 1), length: token.range.length + 1)
                if isActive(r) { dim(text, r) } else { hide(text, r) }
            case .link:
                let bracket = NSRange(location: token.range.location, length: 1)
                if string.character(at: bracket.location) == 0x5B /* [ */ {
                    if isActive(token.range) { dim(text, bracket) } else { hide(text, bracket) }
                }
            default:
                break
            }
        }

        // Pictures: a line that's only an image, or an image pair's HTML, becomes a card.
        for token in tokens where valid(token.range) {
            if isActive(token.range) {
                if token.kind == .image, token.range.length >= 2,
                   string.substring(with: NSRange(location: token.range.location, length: 2)) == "![" {
                    dim(text, NSRange(location: token.range.location, length: 2))
                }
                continue
            }
            switch token.kind {
            case .image:
                let line = string.lineRange(for: token.range)
                let content = string.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
                if content == string.substring(with: token.range), let card = card(forImage: content) {
                    showCard(card, in: text, line: line)
                } else {
                    inlineImage(text, token.range, string)
                }
            case .html:
                let source = string.substring(with: token.range)
                guard let card = card(forPair: source) else { continue }
                let first = string.lineRange(for: NSRange(location: token.range.location, length: 0))
                showCard(card, in: text, line: first)
                let restStart = NSMaxRange(first)
                let restEnd = min(length, NSMaxRange(string.lineRange(for: NSRange(location: max(token.range.location, NSMaxRange(token.range) - 1), length: 0))))
                if restEnd > restStart { collapse(text, NSRange(location: restStart, length: restEnd - restStart)) }
            default:
                break
            }
        }

        for word in flagged {
            for range in MarkdownStyler.wordRanges(of: word, in: string) {
                text.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                    .underlineColor: PlatformColor.systemRed], range: range)
            }
        }
    }

    // MARK: Cards

    /// `![alt](/images/posts/x.webp)` (or the older `{{site.baseurl}}/images/posts/x.webp`) → a card for x.webp.
    static func card(forImage markdown: String) -> ImageCard? {
        guard let match = markdown.wholeMatch(of: /!\[(.*)\]\((.+)\)/) else { return nil }
        let filename = imageFilename(in: String(match.output.2))
        return ImageCard(filenames: [filename], alts: [String(match.output.1)])
    }

    /// `<div class="image-pair">` with two `<img src alt>` → a card for both.
    static func card(forPair html: String) -> ImageCard? {
        guard html.hasPrefix("<div class=\"image-pair\">") else { return nil }
        var filenames: [String] = [], alts: [String] = []
        for tag in html.matches(of: /<img[^>]*>/) {
            let img = String(tag.output)
            guard let src = img.firstMatch(of: /src="([^"]*)"/) else { continue }
            filenames.append(imageFilename(in: String(src.output.1)))
            alts.append(img.firstMatch(of: /alt="([^"]*)"/).map { String($0.output.1) } ?? "")
        }
        return filenames.isEmpty ? nil : ImageCard(filenames: filenames, alts: alts)
    }

    /// The bare filename for images in `images/posts/`, or the whole source for anything else.
    static func imageFilename(in source: String) -> String {
        if let match = source.firstMatch(of: /images\/posts\/([^\s)"'?#]+)/) { return String(match.output.1) }
        return source
    }

    private static func showCard(_ card: ImageCard, in text: NSMutableAttributedString, line: NSRange) {
        hide(text, line)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = cardHeight
        paragraph.maximumLineHeight = cardHeight
        text.addAttributes([.paragraphStyle: paragraph, .imageCard: card], range: line)
    }

    /// An image inside a sentence: its alt text, tinted, the rest hidden.
    private static func inlineImage(_ text: NSMutableAttributedString, _ range: NSRange, _ string: NSString) {
        let source = string.substring(with: range) as NSString
        let close = source.range(of: "](", options: .backwards)
        guard close.location != NSNotFound, close.location >= 2 else { return }
        hide(text, NSRange(location: range.location, length: 2))
        text.addAttribute(.foregroundColor, value: PlatformColor.systemBlue, range: NSRange(location: range.location + 2, length: close.location - 2))
        hide(text, NSRange(location: range.location + close.location, length: range.length - close.location))
    }

    // MARK: Attributes

    static var hiddenFont: PlatformFont { PlatformFont.systemFont(ofSize: 0.01) }

    static func hide(_ text: NSMutableAttributedString, _ range: NSRange) {
        text.addAttributes([.font: hiddenFont, .foregroundColor: PlatformColor.clear], range: range)
        text.removeAttribute(.underlineStyle, range: range)
        text.removeAttribute(.strikethroughStyle, range: range)
    }

    /// Hidden, with no height: front matter and the lines of an image pair after the card.
    static func collapse(_ text: NSMutableAttributedString, _ range: NSRange) {
        hide(text, range)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 0.1
        paragraph.maximumLineHeight = 0.1
        text.addAttribute(.paragraphStyle, value: paragraph, range: range)
    }

    static func dim(_ text: NSMutableAttributedString, _ range: NSRange) {
        text.addAttribute(.foregroundColor, value: PlatformColor.tertiaryLabelColorCompat, range: range)
    }

    /// Bold or italic added to whatever font each part of the range already has (a heading, say).
    static func addTraits(bold: Bool, italic: Bool, to text: NSMutableAttributedString, in range: NSRange) {
        text.enumerateAttribute(.font, in: range) { value, sub, _ in
            guard let font = value as? PlatformFont, font.pointSize > 1 else { return }
            #if os(macOS)
            var converted = font
            if bold { converted = NSFontManager.shared.convert(converted, toHaveTrait: .boldFontMask) }
            if italic { converted = NSFontManager.shared.convert(converted, toHaveTrait: .italicFontMask) }
            #else
            var traits = font.fontDescriptor.symbolicTraits
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            let converted = font.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
            #endif
            text.addAttribute(.font, value: converted, range: sub)
        }
    }
}

// MARK: Drawing cards

/// Loads the pictures cards show: a draft's own files right away, published ones from the site in
/// the background (the card redraws when one arrives).
final class ImageCardLoader: @unchecked Sendable {
    /// A filename's local file or web address; nil draws a placeholder.
    var resolve: (String) -> URL? = { _ in nil }
    /// Called on the main thread when a picture finishes loading.
    var onLoad: () -> Void = {}

    private let cache = NSCache<NSString, CGImage>()
    private let lock = NSLock()
    private var loading: Set<URL> = []
    private var failed: Set<URL> = []

    func image(for filename: String) -> CGImage? {
        guard let url = resolve(filename) else { return nil }
        if let cached = cache.object(forKey: url.absoluteString as NSString) { return cached }
        if url.isFileURL {
            guard let image = Self.thumbnail(from: CGImageSourceCreateWithURL(url as CFURL, nil)) else { return nil }
            cache.setObject(image, forKey: url.absoluteString as NSString)
            return image
        }
        fetch(url)
        return nil
    }

    private func fetch(_ url: URL) {
        let start = lock.withLock {
            let start = !loading.contains(url) && !failed.contains(url)
            if start { loading.insert(url) }
            return start
        }
        guard start else { return }
        Task.detached { [weak self] in
            let data = try? await URLSession.shared.data(from: url).0
            let image = data.flatMap { Self.thumbnail(from: CGImageSourceCreateWithData($0 as CFData, nil)) }
            guard let self else { return }
            self.finished(url, image: image)
            if let image {
                self.cache.setObject(image, forKey: url.absoluteString as NSString)
                await MainActor.run { self.onLoad() }
            }
        }
    }

    private func finished(_ url: URL, image: CGImage?) {
        lock.withLock {
            loading.remove(url)
            if image == nil { failed.insert(url) }
        }
    }

    private static func thumbnail(from source: CGImageSource?) -> CGImage? {
        guard let source else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1200]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A line drawn as its picture card instead of its characters.
final class ImageCardFragment: NSTextLayoutFragment {
    let card: ImageCard
    let loader: ImageCardLoader

    init(card: ImageCard, loader: ImageCardLoader, textElement: NSTextElement, range: NSTextRange?) {
        self.card = card
        self.loader = loader
        super.init(textElement: textElement, range: range)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The width to draw in: the text container's, since the fragment's own frame is only as wide as
    /// its (hidden, tiny) characters.
    private var availableWidth: CGFloat {
        guard let container = textLayoutManager?.textContainer else { return 560 }
        return max(40, container.size.width - container.lineFragmentPadding * 2)
    }

    override var renderingSurfaceBounds: CGRect {
        CGRect(x: 0, y: 0, width: availableWidth, height: WriteStyler.cardHeight)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        let height = WriteStyler.cardHeight - 16
        let frame = CGRect(x: point.x, y: point.y + 8, width: min(availableWidth, 560), height: height)
        let gap: CGFloat = 8
        let count = CGFloat(card.filenames.count)
        let slot = (frame.width - gap * (count - 1)) / count
        for (index, filename) in card.filenames.enumerated() {
            let rect = CGRect(x: frame.minX + CGFloat(index) * (slot + gap), y: frame.minY, width: slot, height: frame.height)
            let alt = index < card.alts.count ? card.alts[index] : ""
            if let image = loader.image(for: filename) {
                drawImage(image, in: rect, context: context)
            } else {
                drawPlaceholder(alt.isEmpty ? filename : alt, in: rect, context: context)
            }
        }
    }

    private func drawImage(_ image: CGImage, in slot: CGRect, context: CGContext) {
        let size = CGSize(width: image.width, height: image.height)
        let scale = min(slot.width / size.width, slot.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        let rect = CGRect(x: slot.minX, y: slot.minY, width: fitted.width, height: fitted.height)
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.clip()
        // The view's context has y going down; CGImage draws with y going up.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: fitted))
        context.restoreGState()
    }

    private func drawPlaceholder(_ label: String, in slot: CGRect, context: CGContext) {
        let rect = CGRect(x: slot.minX, y: slot.minY, width: slot.width, height: min(slot.height, slot.width * 0.66))
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil))
        context.setFillColor(PlatformColor.secondaryLabelColorCompat.withAlphaComponent(0.12).cgColor)
        context.fillPath()
        let attributed = NSAttributedString(string: label, attributes: [
            .font: PlatformFont.systemFont(ofSize: 13),
            .foregroundColor: PlatformColor.secondaryLabelColorCompat,
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let truncated = CTLineCreateTruncatedLine(line, Double(rect.width - 24), .end,
                                                  CTLineCreateWithAttributedString(NSAttributedString(string: "…"))) ?? line
        let width = CTLineGetTypographicBounds(truncated, nil, nil, nil)
        context.textMatrix = .identity
        context.translateBy(x: rect.midX - width / 2, y: rect.midY + 4)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(truncated, context)
        context.restoreGState()
    }
}
