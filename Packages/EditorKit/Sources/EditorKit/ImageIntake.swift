import Foundation
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Where images dropped on or pasted into the editor go, instead of becoming text (a file path, or
/// nothing). The cursor is at the drop point when these run, so an inserted image lands there.
public struct ImageIntake {
    /// Image files: dragged from Finder, or copied there and pasted.
    public var files: ([URL]) -> Void
    /// Image data with no file: a screenshot on the clipboard, or a picture dragged from a browser.
    public var data: ([Data]) -> Void

    public init(files: @escaping ([URL]) -> Void, data: @escaping ([Data]) -> Void) {
        self.files = files
        self.data = data
    }

    static func isImage(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }
}

#if os(macOS)
/// The editor's text view: hands image drops and pastes to an `ImageIntake`; everything else is
/// plain-text editing as usual.
final class MarkdownNSTextView: NSTextView {
    var behavior = EditorBehavior()
    var imageIntake: ImageIntake? {
        get { behavior.imageIntake }
        set { behavior.imageIntake = newValue }
    }
    /// Where Paste reads from; tests use their own.
    var pasteSource: NSPasteboard = .general

    private static let imageDataTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
                                                                        NSPasteboard.PasteboardType(UTType.heic.identifier)]

    /// The images on a pasteboard: files first, then raw image data. Empty when it holds text or other files.
    static func images(on pasteboard: NSPasteboard) -> (files: [URL], data: [Data]) {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let files = urls.filter(ImageIntake.isImage)
        if !files.isEmpty, files.count == urls.count { return (files, []) }
        if !urls.isEmpty { return ([], []) }
        // A copied screenshot has image data and no text; copied text from a web page can carry
        // an image too, and should paste as text.
        if pasteboard.string(forType: .string) != nil { return ([], []) }
        for type in imageDataTypes {
            if let data = pasteboard.data(forType: type) { return ([], [data]) }
        }
        return ([], [])
    }

    func registerImageDragTypes() {
        registerForDraggedTypes(Array(Set(registeredDraggedTypes + [.fileURL] + Self.imageDataTypes)))
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let imageIntake, isEditable else { return super.performDragOperation(sender) }
        let images = Self.images(on: sender.draggingPasteboard)
        guard !images.files.isEmpty || !images.data.isEmpty else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        let index = characterIndexForInsertion(at: point)
        setSelectedRange(NSRange(location: index, length: 0))
        window?.makeFirstResponder(self)
        if !images.files.isEmpty { imageIntake.files(images.files) } else { imageIntake.data(images.data) }
        return true
    }

    override func paste(_ sender: Any?) {
        if let imageIntake, isEditable {
            let images = Self.images(on: pasteSource)
            if !images.files.isEmpty { return imageIntake.files(images.files) }
            if !images.data.isEmpty { return imageIntake.data(images.data) }
        }
        if isEditable, pasteWebAddress(pasteSource.string(forType: .string)) { return }
        super.paste(sender)
    }

    /// A web address: the app's first (a new link post's link), then a link around selected text.
    private func pasteWebAddress(_ string: String?) -> Bool {
        guard let string, let url = MarkdownFormatting.webURL(in: string) else { return false }
        if behavior.pasteURL?(url) == true { return true }
        guard let edit = TextEditing.linkEdit(pasting: string, over: selectedRange(), in: self.string as NSString) else { return false }
        TextEditing.apply(edit, to: self)
        return true
    }
}
#else
/// The editor's text view: hands pasted images to an `ImageIntake`.
final class MarkdownUITextView: UITextView {
    var behavior = EditorBehavior()
    var imageIntake: ImageIntake? {
        get { behavior.imageIntake }
        set { behavior.imageIntake = newValue }
    }

    private static let pastedImageTypes = [
        UTType.heic.identifier,
        UTType.jpeg.identifier,
        UTType.tiff.identifier,
        UTType.png.identifier,
    ]

    private var pastedImages: [Data] {
        let board = UIPasteboard.general
        guard board.hasImages, !board.hasStrings, !board.hasURLs else { return [] }
        var result: [Data] = []
        for index in 0..<board.numberOfItems {
            let itemSet = IndexSet(integer: index)
            if let data = Self.pastedImageTypes.lazy.compactMap({ board.data(forPasteboardType: $0, inItemSet: itemSet)?.first }).first {
                result.append(data)
            } else if let image = board.values(forPasteboardType: UTType.image.identifier, inItemSet: itemSet)?.first as? UIImage,
                      let png = image.pngData() {
                result.append(png)
            }
        }
        return !result.isEmpty ? result : (board.images ?? []).compactMap { $0.pngData() }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), imageIntake != nil, isEditable, UIPasteboard.general.hasImages {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if let imageIntake, isEditable {
            let images = pastedImages
            if !images.isEmpty { return imageIntake.data(images) }
        }
        if isEditable, let string = UIPasteboard.general.string, let url = MarkdownFormatting.webURL(in: string) {
            if behavior.pasteURL?(url) == true { return }
            if let edit = TextEditing.linkEdit(pasting: string, over: selectedRange, in: textStorage.string as NSString) {
                return TextEditing.apply(edit, to: self)
            }
        }
        super.paste(sender)
    }
}
#endif
