import SwiftUI
import SyncEngine
import UniformTypeIdentifiers

struct MarkdownExport: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

struct DraftRecoveryView: View {
    let drafts: Drafts
    let id: Draft.ID
    @Environment(\.dismiss) private var dismiss
    @State private var revisions: [Draft] = []
    @State private var selected: Int?
    @State private var exporting = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack {
                if let problem { Text(problem).foregroundStyle(.red) }
                Text("The latest 50 saved text revisions are kept on this device. Restoring changes the text only and preserves the current GitHub connection.")
                    .font(.callout).padding()
                Picker("Revision", selection: $selected) {
                    Text("Current draft").tag(Int?.none)
                    ForEach(revisions.indices, id: \.self) { index in
                        Text(revisions[index].updatedAt.formatted(date: .abbreviated, time: .standard))
                            .tag(Optional(index))
                    }
                }.padding(.horizontal)
                ScrollView { Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                HStack {
                    Button("Export Markdown…") { exporting = true }
                    Button("Restore This Text") {
                        drafts.restoreText(text, for: id)
                        if let error = drafts.saveProblems[id] { problem = error } else { dismiss() }
                    }.disabled(selected == nil || drafts.draft(id)?.isMerged != false)
                }.padding()
            }
            .navigationTitle("Draft History")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task {
                drafts.flushSaves()
                do { revisions = try drafts.store.revisions(for: id) }
                catch { problem = error.localizedDescription }
            }
            .fileExporter(isPresented: $exporting, document: MarkdownExport(text: text), contentType: .plainText,
                          defaultFilename: drafts.draft(id)?.path.filename ?? "draft.md") { result in
                if case .failure(let error) = result { problem = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(minWidth: 650, minHeight: 500)
        #endif
    }

    private var text: String {
        selected.map { revisions[$0].text } ?? drafts.draft(id)?.text ?? ""
    }
}

/// Damaged originals remain untouched. Recover a snapshot as a new local draft.
struct UnreadableDraftsView: View {
    let drafts: Drafts
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var export: MarkdownExport?
    @State private var exporting = false

    var body: some View {
        NavigationStack {
            List {
                Text("Original files remain on this device. A recovered copy starts as a new draft; review it before syncing to avoid publishing a duplicate.")
                if let problem { Text(problem).foregroundStyle(.red) }
                ForEach(drafts.unreadableFiles, id: \.self) { name in
                    VStack(alignment: .leading) {
                        Text(name).font(.caption.monospaced())
                        Button("Recover Latest Saved Text") {
                            do {
                                guard let id = UUID(uuidString: String(name.dropLast(5))),
                                      let revision = try drafts.store.revisions(for: id).first else {
                                    problem = "No readable history exists for this file. Export the original for manual recovery."
                                    return
                                }
                                try drafts.recoverCopy(revision)
                                dismiss()
                            } catch { problem = error.localizedDescription }
                        }
                        Button("Export Original…") {
                            do {
                                let data = try Data(contentsOf: drafts.store.directory.appending(path: name))
                                export = MarkdownExport(text: String(decoding: data, as: UTF8.self))
                                exporting = true
                            } catch { problem = error.localizedDescription }
                        }
                    }
                }
            }
            .navigationTitle("Recover Drafts")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: export, contentType: .plainText, defaultFilename: "damaged-draft.json") { result in
                if case .failure(let error) = result { problem = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(minWidth: 600, minHeight: 400)
        #endif
    }
}
