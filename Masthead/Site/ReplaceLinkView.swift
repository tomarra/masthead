import SiteKit
import SwiftUI
import SyncEngine

/// Replace…: the post at the broken link, an Internet Archive copy from around the post's date, and
/// a field for the new URL. The edit swaps the URL in place; nothing else in the file changes.
struct ReplaceLinkView: View {
    let health: LinkHealth
    let link: BrokenLink
    let post: IndexedPost?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var newURL = ""
    @State private var suggestion: ArchiveSnapshot?
    @State private var isLooking = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Post", value: post.map { $0.title ?? $0.slug } ?? link.path)
                    if let post { LabeledContent("Date", value: post.date.formattedShort) }
                    LabeledContent("Status") { StatusBadge(status: link.status) }
                    if !link.detail.isEmpty {
                        Text(link.detail).font(.callout).foregroundStyle(.secondary)
                    }
                }

                Section("In the post") {
                    if let context = context(in: health.texts[link.path]) {
                        Text(context).font(.callout.monospaced()).textSelection(.enabled)
                    } else if health.texts[link.path] == nil {
                        ProgressView()
                    } else {
                        Text("This link isn't in the file any more.").foregroundStyle(.secondary)
                    }
                }

                Section("Internet Archive") {
                    if isLooking {
                        HStack { ProgressView().controlSize(.small); Text("Looking for an archived copy…").foregroundStyle(.secondary) }
                    } else if let suggestion {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(suggestion.url.absoluteString).font(.callout).textSelection(.enabled)
                            if let timestamp = suggestion.timestamp {
                                Text("Archived \(timestamp.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            HStack {
                                Button("Use This Copy") { newURL = suggestion.url.absoluteString }
                                    .disabled(newURL == suggestion.url.absoluteString)
                                Button("Open", systemImage: "safari") { openURL(suggestion.url) }
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        Text("The Wayback Machine has no copy of this page. Paste a new URL, or unlink or ignore it instead.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextField("New URL", text: $newURL, prompt: Text("https://"))
                        .textContentType(.URL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    if let after = preview {
                        Text(after).font(.callout.monospaced()).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Replace with")
                } footer: {
                    Text("Replaces \(link.url) everywhere it appears in this file. It goes into the fix PR with the other fixes.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Replace Link")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Replace") {
                        health.stage(LinkFix(link: link, action: .replace(with: trimmed)))
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 520)
        #endif
        .task { await lookUp() }
    }

    private var trimmed: String { newURL.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isValid: Bool {
        guard trimmed != link.url, let url = URL(string: trimmed), let scheme = url.scheme, url.host() != nil else { return false }
        return scheme == "https" || scheme == "http"
    }

    private func lookUp() async {
        isLooking = true
        suggestion = await health.suggestion(for: link, near: post.flatMap { Self.day($0.date) })
        if newURL.isEmpty, let suggestion { newURL = suggestion.url.absoluteString }
        isLooking = false
    }

    /// The line holding the link, trimmed to about 200 characters around it.
    private func context(in text: String?) -> String? {
        guard let text, let occurrence = LinkEditor.occurrences(of: link.url, in: text).first else { return nil }
        let line = text.split(separator: "\n", omittingEmptySubsequences: false)[occurrence.line - 1]
        return Self.excerpt(String(line), around: link.url)
    }

    /// The line as it will read after the replacement.
    private var preview: String? {
        guard isValid, let edited = health.preview(link, replacingWith: trimmed),
              let occurrence = LinkEditor.occurrences(of: trimmed, in: edited).first else { return nil }
        let line = edited.split(separator: "\n", omittingEmptySubsequences: false)[occurrence.line - 1]
        return "→ " + Self.excerpt(String(line), around: trimmed)
    }

    static func excerpt(_ line: String, around needle: String, radius: Int = 90) -> String {
        guard line.count > radius * 2 + needle.count, let range = line.range(of: needle) else { return line }
        let start = line.index(range.lowerBound, offsetBy: -radius, limitedBy: line.startIndex) ?? line.startIndex
        let end = line.index(range.upperBound, offsetBy: radius, limitedBy: line.endIndex) ?? line.endIndex
        return (start > line.startIndex ? "…" : "") + line[start..<end] + (end < line.endIndex ? "…" : "")
    }

    static func day(_ date: PostDate) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: date.year, month: date.month, day: date.day, hour: 12))
    }
}
