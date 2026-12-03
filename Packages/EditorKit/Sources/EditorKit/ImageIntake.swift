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
    var imageIntake: ImageIntake?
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
        super.paste(sender)
    }
}
#else
/// The editor's text view: hands pasted images to an `ImageIntake`.
final class MarkdownUITextView: UITextView {
    var imageIntake: ImageIntake?

    private var pastedImages: [Data] {
        let board = UIPasteboard.general
        guard board.hasImages, !board.hasStrings, !board.hasURLs else { return [] }
        return (board.images ?? []).compactMap { $0.pngData() }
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
        super.paste(sender)
    }
}
#endif
