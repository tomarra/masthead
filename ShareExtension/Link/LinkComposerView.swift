import SwiftUI

/// The link-post composer: title, link, commentary and tags, then "Save Draft" or
/// "Open in Masthead". Laid out like the app's own sheets (Add Image).
struct LinkComposerView: View {
    @Bindable var model: LinkShareModel

    var body: some View {
        NavigationStack {
            Group {
                if model.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    form
                }
            }
            .navigationTitle("New Link Post")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: model.cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Draft", action: save)
                        .disabled(!model.canSave)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Open in Masthead", systemImage: "arrow.up.forward.app", action: saveAndOpen)
                        .labelStyle(.titleAndIcon)
                        .disabled(!model.canSave)
                }
            }
            #endif
        }
        #if os(macOS)
        .safeAreaInset(edge: .bottom) { macButtons }
        .frame(minWidth: 440, idealWidth: 480, minHeight: 460, idealHeight: 520)
        #endif
        .alert("Couldn't Save", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }

    private var form: some View {
        Form {
            Section {
                TextField("Title", text: $model.composer.title, prompt: Text("Page title"), axis: .vertical)
                    .lineLimit(1...3)
                TextField("Link", text: $model.composer.linkURL, prompt: Text("https://"))
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
            }
            Section("Commentary") {
                TextEditor(text: $model.composer.commentary)
                    .fontDesign(.monospaced)
                    .frame(minHeight: 140)
            }
            Section {
                TextField("Tags", text: $model.composer.tags, prompt: Text("apple software"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            } footer: {
                Text("Separate tags with spaces.")
            }
        }
        .formStyle(.grouped)
    }

    #if os(macOS)
    private var macButtons: some View {
        HStack {
            Button("Cancel", action: model.cancel)
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("Open in Masthead", action: saveAndOpen)
                .disabled(!model.canSave)
            Button("Save Draft", action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave)
        }
        .padding()
        .background(.bar)
    }
    #endif

    private func save() { Task { await model.save(openApp: false) } }
    private func saveAndOpen() { Task { await model.save(openApp: true) } }
}
