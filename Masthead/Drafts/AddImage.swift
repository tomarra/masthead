import EditorKit
import PhotosUI
import SiteKit
import SwiftUI
import SyncEngine
import UniformTypeIdentifiers

/// An image converted and saved with the draft, waiting for its alt text and caption.
struct PendingImage: Identifiable {
    let filename: String
    let fileURL: URL?
    var id: String { filename }
}

/// Adding an image to a draft: the picked photo or file, its WebP conversion, then the details sheet.
/// The editor owns it, so Insert › Image… works with the toolbar item hidden.
@MainActor
@Observable
final class ImageImport {
    var photo: PhotosPickerItem?
    var importsFile = false
    private(set) var isProcessing = false
    /// The image whose details sheet is showing.
    var pending: PendingImage?
    /// More images from the same drop or paste, each getting its sheet in turn.
    private var waiting: [PendingImage] = []
    var problem: String?

    /// Converts and saves the image, then shows its details sheet (after any already showing).
    func add(to drafts: Drafts, id: Draft.ID, suggestedName: String?, load: () async throws -> Data) async {
        isProcessing = true
        defer { isProcessing = false }
        do {
            let data = try await load()
            let filename = try await drafts.addImage(data, suggestedName: suggestedName, to: id)
            let image = PendingImage(filename: filename, fileURL: drafts.imageFiles(for: id)[filename])
            if pending == nil { pending = image } else { waiting.append(image) }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Images dropped on the editor or pasted into it.
    func add(files: [URL], data: [Data], to drafts: Drafts, id: Draft.ID) async {
        for url in files { await add(file: url, to: drafts, id: id) }
        for item in data { await add(to: drafts, id: id, suggestedName: nil) { item } }
    }

    /// The next waiting image's sheet, once the last one closed.
    func showNext() {
        guard pending == nil, !waiting.isEmpty else { return }
        pending = waiting.removeFirst()
    }

    /// For the editor: drops and pastes go through the same conversion and details sheet.
    func intake(drafts: Drafts, id: Draft.ID) -> ImageIntake {
        ImageIntake(files: { urls in Task { await self.add(files: urls, data: [], to: drafts, id: id) } },
                    data: { items in Task { await self.add(files: [], data: items, to: drafts, id: id) } })
    }

    /// A picked or dropped file.
    func add(file url: URL, to drafts: Drafts, id: Draft.ID) async {
        await add(to: drafts, id: id, suggestedName: url.deletingPathExtension().lastPathComponent) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: url)
        }
    }
}

/// "Add Image" in the editor's toolbar: Photos or Files.
struct AddImageMenu: View {
    @Bindable var images: ImageImport

    var body: some View {
        Menu {
            #if os(macOS)
            // Files first on the Mac, where screenshots and exports live; dragging onto the text works too.
            Button("Choose File…", systemImage: "folder") { images.importsFile = true }
            photoPicker
            #else
            photoPicker
            Button("Choose File…", systemImage: "folder") { images.importsFile = true }
            #endif
        } label: {
            if images.isProcessing {
                ProgressView().controlSize(.small)
            } else {
                Label("Add Image", systemImage: "photo.badge.plus")
            }
        }
        .disabled(images.isProcessing)
        .help("Add a photo or screenshot (⇧⌘I), or drop one on the text; it's converted to WebP with location and camera data removed")
    }

    private var photoPicker: some View {
        PhotosPicker(selection: $images.photo, matching: .images, photoLibrary: .shared()) {
            Label("Photo Library…", systemImage: "photo.on.rectangle")
        }
    }
}

extension View {
    /// The pickers, conversion and details sheet behind `ImageImport`, attached to the editor.
    func imageImport(_ images: ImageImport, drafts: Drafts, id: Draft.ID, editor: MarkdownEditorProxy) -> some View {
        modifier(ImageImportFlow(images: images, drafts: drafts, id: id, editor: editor))
    }
}

private struct ImageImportFlow: ViewModifier {
    @Bindable var images: ImageImport
    let drafts: Drafts
    let id: Draft.ID
    let editor: MarkdownEditorProxy

    func body(content: Content) -> some View {
        content
            .onChange(of: images.photo) { _, item in
                guard let item else { return }
                images.photo = nil
                Task {
                    await images.add(to: drafts, id: id, suggestedName: nil) {
                        guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                        return data
                    }
                }
            }
            .fileImporter(isPresented: $images.importsFile, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                Task { await images.add(file: url, to: drafts, id: id) }
            }
            .sheet(item: $images.pending, onDismiss: { images.showNext() }) { image in
                ImageDetailsSheet(image: image, drafts: drafts, id: id, editor: editor)
            }
            .alert("Couldn't Add the Image", isPresented: Binding(get: { images.problem != nil },
                                                                 set: { if !$0 { images.problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(images.problem ?? "")
            }
    }
}

/// Alt text, an optional caption and whether it's the post's cover image, then the markdown goes in at the cursor.
struct ImageDetailsSheet: View {
    let image: PendingImage
    let drafts: Drafts
    let id: Draft.ID
    let editor: MarkdownEditorProxy

    @Environment(\.dismiss) private var dismiss
    @State private var alt = ""
    @State private var caption = ""
    @State private var isCover = false
    @State private var inserted = false

    var body: some View {
        #if os(macOS)
        macBody
        #else
        NavigationStack {
            Form {
                Section {
                    Thumbnail(url: image.fileURL)
                        .frame(maxWidth: .infinity, maxHeight: 220)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    TextField("Alt text", text: $alt, prompt: Text("Describe the image for screen readers"), axis: .vertical)
                        .lineLimit(1...4)
                    TextField("Caption", text: $caption, prompt: Text("Optional, shown under the image"), axis: .vertical)
                        .lineLimit(1...4)
                } footer: {
                    Text(image.filename).fontDesign(.monospaced)
                }
                if drafts.draft(id)?.layout == .post {
                    Toggle("Use as the cover image", isOn: $isCover)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Image")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert") { insert() }
                }
            }
        }
        .onDisappear {
            if !inserted { drafts.discardImage(image.filename, from: id) }
        }
        #endif
    }

    #if os(macOS)
    /// The Mac's sheet: the picture beside its fields, Cancel and Insert at the bottom right.
    private var macBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Image").font(.headline)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 6) {
                    Thumbnail(url: image.fileURL)
                        .frame(width: 200, height: 160)
                        .clipShape(.rect(cornerRadius: 6))
                    Text(image.filename).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(width: 200)
                }
                Form {
                    TextField("Alt text:", text: $alt, prompt: Text("Describe the image for screen readers"), axis: .vertical)
                        .lineLimit(2...4)
                    TextField("Caption:", text: $caption, prompt: Text("Optional, shown under the image"), axis: .vertical)
                        .lineLimit(1...3)
                    if drafts.draft(id)?.layout == .post {
                        Toggle("Use as the cover image", isOn: $isCover)
                    }
                }
                .formStyle(.columns)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Insert") { insert() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
        .onDisappear {
            if !inserted { drafts.discardImage(image.filename, from: id) }
        }
    }
    #endif

    private func insert() {
        inserted = true
        let block = PostImage.markdown(filename: image.filename, alt: alt, caption: caption)
        if !editor.insertBlock(block), let text = drafts.draft(id)?.text {
            drafts.setText(MarkdownEditorProxy.appendingBlock(block, to: text), for: id)
        }
        if isCover, let draft = drafts.draft(id), var post = draft.post {
            post.image = image.filename
            drafts.setText(post.serialized(), for: id)
        }
        dismiss()
    }
}

/// A local image file, decoded by ImageIO (which reads WebP).
struct Thumbnail: View {
    let url: URL?

    var body: some View {
        if let url, let image = load(url) {
            image.resizable().scaledToFit()
        } else {
            Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
        }
    }

    private func load(_ url: URL) -> Image? {
        #if os(macOS)
        NSImage(contentsOf: url).map(Image.init(nsImage:))
        #else
        UIImage(contentsOfFile: url.path()).map(Image.init(uiImage:))
        #endif
    }
}
