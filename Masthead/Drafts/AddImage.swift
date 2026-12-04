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
/// Two converted images waiting for their alt text and captions, for an image pair.
struct PendingPair: Identifiable {
    let images: [PendingImage]
    var id: String { images.map(\.filename).joined(separator: "+") }
}

@MainActor
@Observable
final class ImageImport {
    enum FileMode { case single, pair }

    var photo: PhotosPickerItem?
    /// The photo picker without its menu item, for the iPhone keyboard bar.
    var showsPhotoPicker = false
    var importsFile = false {
        didSet { if importsFile { fileMode = .single } }
    }
    /// Choose File… for an image pair: two files.
    var importsPairFiles = false {
        didSet { if importsPairFiles { fileMode = .pair } }
    }
    /// Which kind of file import is showing; kept after it closes, for its result.
    private(set) var fileMode: FileMode = .single
    var showsPairPicker = false
    var pairPhotos: [PhotosPickerItem] = []
    private(set) var isProcessing = false
    /// The image whose details sheet is showing.
    var pending: PendingImage?
    /// The image pair whose details sheet is showing.
    var pendingPair: PendingPair?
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

    /// Converts both images of a pair, then shows the pair's details sheet.
    func addPair(to drafts: Drafts, id: Draft.ID, loads: [(suggestedName: String?, load: () async throws -> Data)]) async {
        guard loads.count == 2 else {
            problem = "Pick two images for an image pair."
            return
        }
        isProcessing = true
        defer { isProcessing = false }
        var images: [PendingImage] = []
        do {
            for item in loads {
                let data = try await item.load()
                let filename = try await drafts.addImage(data, suggestedName: item.suggestedName, to: id)
                images.append(PendingImage(filename: filename, fileURL: drafts.imageFiles(for: id)[filename]))
            }
            pendingPair = PendingPair(images: images)
        } catch {
            for image in images { drafts.discardImage(image.filename, from: id) }
            problem = error.localizedDescription
        }
    }

    /// Image Pair…: two files on the Mac, two photos elsewhere.
    func startPair() {
        #if os(macOS)
        importsPairFiles = true
        #else
        showsPairPicker = true
        #endif
    }

    static func fileLoad(_ url: URL) -> (suggestedName: String?, load: () async throws -> Data) {
        (url.deletingPathExtension().lastPathComponent, {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Data(contentsOf: url)
        })
    }

    static func photoLoad(_ item: PhotosPickerItem) -> (suggestedName: String?, load: () async throws -> Data) {
        (nil, {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
            return data
        })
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
        let item = Self.fileLoad(url)
        await add(to: drafts, id: id, suggestedName: item.suggestedName, load: item.load)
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
            Divider()
            Button("Image Pair…", systemImage: "rectangle.split.2x1") { images.importsPairFiles = true }
            #else
            photoPicker
            Button("Choose File…", systemImage: "folder") { images.importsFile = true }
            Section("Image Pair") {
                Button("Two Photos…", systemImage: "rectangle.split.2x1") { images.showsPairPicker = true }
                Button("Two Files…", systemImage: "folder") { images.importsPairFiles = true }
            }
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
            // One importer for both, since a view honors only one: the mode says which it was for.
            .fileImporter(isPresented: Binding(get: { images.importsFile || images.importsPairFiles },
                                               set: { if !$0 { images.importsFile = false; images.importsPairFiles = false } }),
                          allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                switch images.fileMode {
                case .single:
                    Task { for url in urls { await images.add(file: url, to: drafts, id: id) } }
                case .pair:
                    Task { await images.addPair(to: drafts, id: id, loads: urls.prefix(3).map(ImageImport.fileLoad)) }
                }
            }
            .photosPicker(isPresented: $images.showsPhotoPicker, selection: $images.photo, matching: .images, photoLibrary: .shared())
            .background {
                // A second photo picker, on a view of its own so both present.
                Color.clear
                    .photosPicker(isPresented: $images.showsPairPicker, selection: $images.pairPhotos, maxSelectionCount: 2,
                                  matching: .images, photoLibrary: .shared())
            }
            .onChange(of: images.pairPhotos) { _, items in
                guard !items.isEmpty else { return }
                images.pairPhotos = []
                Task { await images.addPair(to: drafts, id: id, loads: items.map(ImageImport.photoLoad)) }
            }
            .sheet(item: $images.pending, onDismiss: { images.showNext() }) { image in
                ImageDetailsSheet(image: image, drafts: drafts, id: id, editor: editor)
            }
            .sheet(item: $images.pendingPair) { pair in
                ImagePairSheet(pair: pair, drafts: drafts, id: id, editor: editor)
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
    @State private var name = ImageName()
    @State private var problem: String?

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
                    AltTextSuggestion(imageURL: image.fileURL, alt: $alt)
                    TextField("Caption", text: $caption, prompt: Text("Optional, shown under the image"), axis: .vertical)
                        .lineLimit(1...4)
                    ImageNameField(name: $name)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) }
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
        .onAppear { name.follow(drafts.suggestedImageStem(for: id, alt: alt)) }
        .onChange(of: alt) { _, alt in name.follow(drafts.suggestedImageStem(for: id, alt: alt)) }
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
                    if let problem { Text(problem).font(.caption).foregroundStyle(.red).frame(width: 200) }
                }
                Form {
                    TextField("Alt text:", text: $alt, prompt: Text("Describe the image for screen readers"), axis: .vertical)
                        .lineLimit(2...4)
                    AltTextSuggestion(imageURL: image.fileURL, alt: $alt)
                    TextField("Caption:", text: $caption, prompt: Text("Optional, shown under the image"), axis: .vertical)
                        .lineLimit(1...3)
                    ImageNameField(name: $name, label: "File name:")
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
        .onAppear { name.follow(drafts.suggestedImageStem(for: id, alt: alt)) }
        .onChange(of: alt) { _, alt in name.follow(drafts.suggestedImageStem(for: id, alt: alt)) }
    }
    #endif

    private func insert() {
        let filename: String
        do {
            let stem = name.stem.isEmpty ? drafts.suggestedImageStem(for: id, alt: alt) : name.stem
            filename = try drafts.renameImage(image.filename, toStem: stem, in: id)
        } catch {
            problem = "Couldn't rename the image: \(error.localizedDescription)"
            return
        }
        inserted = true
        let block = PostImage.markdown(filename: filename, alt: alt, caption: caption)
        if !editor.insertBlock(block), let text = drafts.draft(id)?.text {
            drafts.setText(MarkdownEditorProxy.appendingBlock(block, to: text), for: id)
        }
        if isCover, let draft = drafts.draft(id), var post = draft.post {
            post.image = filename
            drafts.setText(post.serialized(), for: id)
        }
        dismiss()
    }
}

/// Alt text suggested by the on-device model: filled in when the sheet opens (unless you've typed),
/// with Suggest Again for another try. Hidden where Apple Intelligence can't look at images.
struct AltTextSuggestion: View {
    let imageURL: URL?
    @Binding var alt: String
    @State private var isSuggesting = false
    @State private var failed = false
    @State private var suggested: String?

    var body: some View {
        if AltTextSuggester.isAvailable, let imageURL {
            HStack(spacing: 6) {
                if isSuggesting {
                    ProgressView().controlSize(.small)
                    Text("Describing the image…")
                } else if failed {
                    Image(systemName: "exclamationmark.triangle")
                    Text("Couldn't suggest alt text")
                } else if suggested != nil, alt == suggested {
                    Image(systemName: "apple.intelligence")
                    Text("Suggested; check it says what matters")
                }
                Spacer(minLength: 0)
                Button(suggested == nil ? "Suggest" : "Suggest Again", systemImage: "apple.intelligence") {
                    Task { await suggest(imageURL, replacing: true) }
                }
                .disabled(isSuggesting)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .task { if alt.isEmpty { await suggest(imageURL, replacing: false) } }
        }
    }

    private func suggest(_ url: URL, replacing: Bool) async {
        isSuggesting = true
        failed = false
        defer { isSuggesting = false }
        do {
            let text = try await AltTextSuggester.suggest(for: url)
            // Typing meanwhile wins over the first, automatic suggestion.
            if replacing || alt.isEmpty || alt == suggested {
                alt = text
                suggested = text
            }
        } catch {
            failed = true
        }
    }
}

/// Alt text and a caption for each image of a pair, then the pair's markup goes in at the cursor.
struct ImagePairSheet: View {
    let pair: PendingPair
    let drafts: Drafts
    let id: Draft.ID
    let editor: MarkdownEditorProxy

    @Environment(\.dismiss) private var dismiss
    @State private var alts = ["", ""]
    @State private var captions = ["", ""]
    @State private var names = [ImageName(), ImageName()]
    @State private var problem: String?
    @State private var inserted = false

    var body: some View {
        NavigationStack {
            Form {
                ForEach(Array(pair.images.enumerated()), id: \.element.id) { index, image in
                    Section {
                        Thumbnail(url: image.fileURL)
                            .frame(maxWidth: .infinity, maxHeight: 160)
                        TextField("Alt text", text: $alts[index], prompt: Text("Describe the image for screen readers"), axis: .vertical)
                            .lineLimit(1...3)
                        AltTextSuggestion(imageURL: image.fileURL, alt: $alts[index])
                        TextField("Caption", text: $captions[index], prompt: Text("Optional, shown under the image"), axis: .vertical)
                            .lineLimit(1...3)
                        ImageNameField(name: $names[index])
                    } header: {
                        Text(index == 0 ? "Left" : "Right")
                    } footer: {
                        if index == pair.images.count - 1, let problem { Text(problem).foregroundStyle(.red) }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Image Pair")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert", action: insert)
                }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 640)
        #endif
        .onDisappear {
            if !inserted { for image in pair.images { drafts.discardImage(image.filename, from: id) } }
        }
        .onAppear { for index in names.indices { names[index].follow(drafts.suggestedImageStem(for: id, alt: alts[index])) } }
        .onChange(of: alts) { _, alts in
            for index in names.indices { names[index].follow(drafts.suggestedImageStem(for: id, alt: alts[index])) }
        }
    }

    private func insert() {
        var items: [PostImage.PairItem] = []
        do {
            for (index, image) in pair.images.prefix(2).enumerated() {
                let stem = names[index].stem.isEmpty ? drafts.suggestedImageStem(for: id, alt: alts[index]) : names[index].stem
                let filename = try drafts.renameImage(image.filename, toStem: stem, in: id)
                items.append(PostImage.PairItem(filename: filename, alt: alts[index], caption: captions[index]))
            }
        } catch {
            problem = "Couldn't rename an image: \(error.localizedDescription)"
            return
        }
        inserted = true
        let block = PostImage.pairMarkdown(items)
        if !editor.insertBlock(block), let text = drafts.draft(id)?.text {
            drafts.setText(MarkdownEditorProxy.appendingBlock(block, to: text), for: id)
        }
        dismiss()
    }
}

/// An image's file name stem as the sheet shows it: the suggestion, following the alt text, until it's
/// typed over.
struct ImageName: Equatable {
    var stem = ""
    var isEdited = false

    mutating func follow(_ suggestion: String) {
        if !isEdited { stem = suggestion }
    }
}

/// The editable file name, `.webp` after it. Typing stops it following the alt text; clearing it
/// goes back to the suggestion.
struct ImageNameField: View {
    @Binding var name: ImageName
    var label = "File name"

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 2) {
                TextField(label, text: Binding(get: { name.stem }, set: { name.stem = $0; name.isEdited = !$0.isEmpty }))
                    .labelsHidden()
                    .fontDesign(.monospaced)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Text(".webp").fontDesign(.monospaced).foregroundStyle(.secondary)
            }
        }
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
