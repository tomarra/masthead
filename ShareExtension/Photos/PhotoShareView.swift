import CaptureKit
import SwiftUI

/// New post, new note or add to a draft, then alt text and a caption for each photo.
struct PhotoShareView: View {
    @Bindable var model: PhotoShareModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Add to", selection: $model.destination) {
                        Text("New Post").tag(PhotoDestination.newPost)
                        Text("New Note").tag(PhotoDestination.newNote)
                        if !model.drafts.isEmpty {
                            Section("Add to Draft") {
                                ForEach(model.drafts) { draft in
                                    Text(model.targetTitle(draft)).tag(PhotoDestination.draft(draft.id))
                                }
                            }
                        }
                    }
                    if model.destination == .newPost {
                        TextField("Title", text: $model.title, prompt: Text("Optional"))
                    }
                    TextField("Text", text: $model.text, prompt: Text(textPrompt), axis: .vertical)
                        .lineLimit(2...6)
                } footer: {
                    if case .draft = model.destination {
                        Text("Added at the end of the draft the next time Masthead opens.")
                    }
                }

                Section {
                    ForEach($model.photos) { $photo in
                        PhotoRow(photo: $photo, thumbnail: model.thumbnails[photo.id])
                    }
                    if model.isConverting {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(model.remaining == 1 ? "Converting a photo…" : "Converting \(model.remaining) photos…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Photos")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Converted to WebP, with location and camera data removed.")
                        if model.failed > 0 {
                            Text(model.failed == 1 ? "One item couldn't be read and was left out." : "\(model.failed) items couldn't be read and were left out.")
                                .foregroundStyle(.orange)
                        }
                        if let problem = model.problem {
                            Text(problem).foregroundStyle(.red)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Masthead")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { model.save() }
                        .disabled(!model.canSave)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 480, idealHeight: 560)
        #endif
    }

    private var textPrompt: String {
        switch model.destination {
        case .newNote: "Optional: the note's words"
        default: "Optional: a paragraph before the photos"
        }
    }
}

private struct PhotoRow: View {
    @Binding var photo: SharedPhoto
    let thumbnail: CGImage?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(.rect(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 6) {
                TextField("Alt text", text: $photo.alt, prompt: Text("Alt text (needed before publishing)"), axis: .vertical)
                    .lineLimit(1...3)
                TextField("Caption", text: $photo.caption, prompt: Text("Caption (optional)"), axis: .vertical)
                    .lineLimit(1...3)
                Text(photo.sizeSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
