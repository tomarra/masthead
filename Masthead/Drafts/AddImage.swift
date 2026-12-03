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

/// "Add Image" in the editor's toolbar: Photos or Files, then the WebP conversion, then the details sheet.
struct AddImageMenu: View {
    let drafts: Drafts
    let id: Draft.ID
    let editor: MarkdownEditorProxy

    @State private var photo: PhotosPickerItem?
    @State private var importsFile = false
    @State private var isProcessing = false
    @State private var pending: PendingImage?
    @State private var problem: String?

    var body: some View {
        Menu {
            PhotosPicker(selection: $photo, matching: .images, photoLibrary: .shared()) {
                Label("Photo Library…", systemImage: "photo.on.rectangle")
            }
            Button("Choose File…", systemImage: "folder") { importsFile = true }
        } label: {
            if isProcessing {
                ProgressView().controlSize(.small)
            } else {
                Label("Add Image", systemImage: "photo.badge.plus")
            }
        }
        .disabled(isProcessing)
        .help("Add a photo or screenshot; it's converted to WebP with location and camera data removed")
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                await add(suggestedName: nil) {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                    return data
                }
            }
        }
        .fileImporter(isPresented: $importsFile, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task {
                await add(suggestedName: url.deletingPathExtension().lastPathComponent) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try Data(contentsOf: url)
                }
            }
        }
        .sheet(item: $pending) { image in
            ImageDetailsSheet(image: image, drafts: drafts, id: id, editor: editor)
        }
        .alert("Couldn't Add the Image", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func add(suggestedName: String?, load: () async throws -> Data) async {
        isProcessing = true
        defer { isProcessing = false }
        do {
            let data = try await load()
            let filename = try await drafts.addImage(data, suggestedName: suggestedName, to: id)
            pending = PendingImage(filename: filename, fileURL: drafts.imageFiles(for: id)[filename])
        } catch {
            problem = error.localizedDescription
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
                if drafts.draft(id)?.layout != .linkPost {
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
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 440)
        #endif
    }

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
