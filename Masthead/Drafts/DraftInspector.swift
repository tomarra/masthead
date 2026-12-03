import SiteKit
import SwiftUI
import SyncEngine

/// The draft's front matter as form fields. Each change edits only that field's line in the file.
struct DraftInspector: View {
    let drafts: Drafts
    let draft: Draft
    /// Every tag the site already uses, most used first, for suggestions.
    let knownTags: [String]

    var body: some View {
        Form {
            Section("Post details") {
                Picker("Type", selection: layout) {
                    Text("Post").tag(PostLayout.post)
                    Text("Link").tag(PostLayout.linkPost)
                    Text("Note").tag(PostLayout.micro)
                }
                .pickerStyle(.segmented)

                if draft.layout != .micro {
                    FrontMatterField("Title", value: draft.post?.title, prompt: "Title") { value in update { $0.title = value } }
                }

                if draft.layout == .linkPost {
                    FrontMatterField("Link", value: draft.post?.linkURL, prompt: "https://", axis: .horizontal) { value in
                        update { $0.linkURL = value }
                    }
                        .textContentType(.URL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                }

                DatePicker("Date", selection: date, displayedComponents: .date)
                    .disabled(draft.isEdit)

                if draft.isEdit {
                    LabeledContent("URL", value: draft.path.permalink)
                        .font(.callout)
                        .help("A published post keeps its date and slug, so its link never breaks")
                } else {
                VStack(alignment: .leading, spacing: 4) {
                    slugField
                    Group {
                        if !Slug.isValid(draft.slug) && draft.hasContent {
                            Text("Letters, numbers, dots, dashes and underscores only").foregroundStyle(.red)
                        } else if draft.customSlug == nil {
                            Text("\(draft.layout == .micro ? "From the first words" : "Follows the title") · \(draft.path.permalink)")
                        } else {
                            Text(draft.path.permalink)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                }
                }
            }

            if draft.layout == .post {
                Section {
                    FrontMatterField("Description", value: draft.post?.description,
                                     prompt: "Shown on the home page and in link previews", showsLabel: false) { value in
                        update { $0.description = value }
                    }
                    .lineLimit(3...8)
                } header: {
                    Text("Description")
                } footer: {
                    let count = draft.post?.description?.count ?? 0
                    Text("\(count) / 160")
                        .foregroundStyle(count > 160 ? .orange : .secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            if draft.layout == .post, draft.post != nil {
                let images = draft.referencedImages
                Section {
                    Picker("Cover image", selection: cover) {
                        Text("None").tag(String?.none)
                        ForEach(images, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .disabled(images.isEmpty)
                } header: {
                    Text("Cover image")
                } footer: {
                    Text(images.isEmpty ? "Add an image to the post to use it as the cover." : "Shown on the home page and in link previews.")
                }
            }

            Section("Tags") {
                TagEditor(tags: tags, suggestions: knownTags)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var slugField: some View {
        let field = TextField("URL slug", text: slug, prompt: Text(draft.layout == .micro
            ? Slug.make(forNote: draft.body, createdAt: draft.createdAt) : Slug.make(from: draft.title ?? "")))
            .autocorrectionDisabled()
        #if os(macOS)
        InspectorFieldLayout(label: "URL slug") {
            field.labelsHidden().textFieldStyle(.roundedBorder)
        }
        #else
        field.textInputAutocapitalization(.never)
        #endif
    }

    // MARK: Bindings into the front matter

    private func update(_ change: (inout Post) -> Void) {
        guard var post = draft.post else { return }
        change(&post)
        drafts.setText(post.serialized(), for: draft.id)
    }

    private var cover: Binding<String?> {
        Binding(get: { draft.post?.image }, set: { value in update { $0.image = value } })
    }

    private var layout: Binding<PostLayout> {
        Binding(get: { draft.layout }, set: { value in update { $0.layout = value } })
    }

    private var slug: Binding<String> {
        Binding(get: { draft.customSlug ?? "" }, set: { drafts.setSlug($0, for: draft.id) })
    }

    private var tags: Binding<[String]> {
        Binding(get: { draft.post?.tags ?? [] }, set: { value in update { $0.tags = value } })
    }

    /// The post's calendar date, shown in the device's calendar. Publish (M3) restamps it.
    private var date: Binding<Date> {
        Binding(
            get: {
                let d = draft.date
                return Calendar.current.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: 12)) ?? .now
            },
            set: { value in
                let c = Calendar.current.dateComponents([.year, .month, .day], from: value)
                update { $0.date = PostDate(year: c.year!, month: c.month!, day: c.day!) }
            }
        )
    }
}

/// A text field for one front-matter string. It keeps what's typed, and writes it to the file without
/// leading or trailing spaces, so a half-typed `Hello ` never turns the line into `title: "Hello "`.
/// Clearing the field removes the key.
struct FrontMatterField: View {
    let label: String
    let value: String?
    let prompt: String
    let axis: Axis
    /// False when a section header already names the field (the Mac shows labels above fields).
    let showsLabel: Bool
    let commit: (String?) -> Void
    @State private var text: String

    init(_ label: String, value: String?, prompt: String, axis: Axis = .vertical, showsLabel: Bool = true,
         commit: @escaping (String?) -> Void) {
        self.label = label
        self.value = value
        self.prompt = prompt
        self.axis = axis
        self.showsLabel = showsLabel
        self.commit = commit
        _text = State(initialValue: value ?? "")
    }

    var body: some View {
        field
            .onChange(of: text) { _, typed in
                // Front-matter values here are one line; a Return becomes a space.
                let trimmed = typed.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                if trimmed != (value ?? "") { commit(trimmed.isEmpty ? nil : trimmed) }
            }
            .onChange(of: value) { _, stored in
                // Edited somewhere else: Markdown mode, a sync, the other device.
                if (stored ?? "") != text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) {
                    text = stored ?? ""
                }
            }
    }
}

extension FrontMatterField {
    @ViewBuilder
    private var field: some View {
        #if os(macOS)
        // A grouped Mac form puts a field's label on the left and right-aligns what's typed, which
        // wraps a description into a narrow ragged column. Label above, bordered field below, instead.
        InspectorFieldLayout(label: showsLabel ? label : nil) {
            TextField(label, text: $text, prompt: Text(prompt), axis: axis)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
        }
        #else
        TextField(label, text: $text, prompt: Text(prompt), axis: axis)
        #endif
    }
}

/// A label over its control, the way Mac inspectors (Pages, Xcode) lay out text fields.
struct InspectorFieldLayout<Content: View>: View {
    let label: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let label {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tags as removable chips plus a field that suggests tags the site already uses.
/// Typed tags are lowercased and lose their spaces, as the site's tags page and cspell expect.
struct TagEditor: View {
    @Binding var tags: [String]
    let suggestions: [String]
    @State private var entry = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            tags.removeAll { $0 == tag }
                        } label: {
                            Label(tag, systemImage: "xmark")
                                .labelStyle(TrailingIconLabelStyle())
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .help("Remove \(tag)")
                    }
                }
            }
            TextField("Add tag", text: $entry, prompt: Text("Add tag"))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit { add(entry) }
                .onChange(of: entry) { _, value in
                    // A space ends a tag, since the file separates tags with spaces.
                    if value.contains(where: \.isWhitespace) { add(value) }
                }
            let matches = matching
            if !matches.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(matches, id: \.self) { tag in
                        Button(tag) { add(tag) }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var matching: [String] {
        let typed = Tags.normalize(entry)
        guard !typed.isEmpty else { return [] }
        return Array(suggestions.filter { $0.hasPrefix(typed) && !tags.contains($0) }.prefix(6))
    }

    private func add(_ input: String) {
        for tag in Tags.split(input).map(Tags.normalize) where !tag.isEmpty && !tags.contains(tag) {
            tags.append(tag)
        }
        entry = ""
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small).foregroundStyle(.secondary)
        }
    }
}

/// Lays children out left to right, wrapping onto new rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
