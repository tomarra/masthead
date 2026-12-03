import CaptureKit
import Foundation
import LinkPresentation
import UniformTypeIdentifiers

/// Reads what the host app shared into a `SharedLinkInput`. Only what's in the share items:
/// Safari's preprocessing results, link metadata the host attached, URLs and text. Never fetches
/// the page.
@MainActor
enum ShareInput {
    /// Link metadata a host app attached with `UIActivityItemSource`/`NSSharingService`, archived.
    static let linkMetadataType = "com.apple.linkpresentation.metadata"

    static func read(_ items: [NSExtensionItem]) async -> SharedLinkInput {
        var urls: [URL] = [], texts: [String] = []
        var pageTitles: [String] = [], metadataTitles: [String] = [], itemTitles: [String] = [], contentTexts: [String] = []
        var pageURLs: [URL] = [], metadataURLs: [URL] = []

        for item in items {
            if let title = item.attributedTitle?.string { itemTitles.append(title) }
            // Safari and many apps put the page title here; others the text they shared.
            if let text = item.attributedContentText?.string { contentTexts.append(text) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier),
                   let page = await javaScriptResults(provider) {
                    pageTitles += [page.title].compactMap(\.self)
                    pageURLs += [page.url].compactMap(\.self)
                    texts += [page.selection].compactMap(\.self)
                }
                if provider.hasItemConformingToTypeIdentifier(linkMetadataType),
                   let metadata = await linkMetadata(provider) {
                    metadataTitles += [metadata.title].compactMap(\.self)
                    metadataURLs += [metadata.url].compactMap(\.self)
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await url(provider) { urls.append(url) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = await text(provider) {
                    texts.append(text)
                }
            }
        }
        // Content text that was also shared as text is a selection, not a title.
        itemTitles += contentTexts.filter { !texts.contains($0) }
        return SharedLinkInput(
            urls: urls + pageURLs + metadataURLs, titles: pageTitles + metadataTitles + itemTitles, texts: texts
        )
    }

    private struct Page: Sendable {
        var title: String?, url: URL?, selection: String?
    }

    /// Safari hands the preprocessing results only as an `NSDictionary` item, so this uses
    /// `loadItem`, deprecated in 27 without a replacement for property-list items. It goes through
    /// `LegacyItemLoading` so the deprecation doesn't warn on every build.
    private static func javaScriptResults(_ provider: NSItemProvider) async -> Page? {
        await withCheckedContinuation { continuation in
            (provider as any LegacyItemLoading).loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, _ in
                let results = (item as? NSDictionary)?[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary
                continuation.resume(returning: results.map {
                    Page(title: $0["title"] as? String, url: ($0["url"] as? String).flatMap(URL.init(string:)),
                         selection: $0["selection"] as? String)
                })
            }
        }
    }

    private static func linkMetadata(_ provider: NSItemProvider) async -> (title: String?, url: URL?)? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: linkMetadataType) { data, _ in
                let metadata = data.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: LPLinkMetadata.self, from: $0) }
                continuation.resume(returning: metadata.map { ($0.title, $0.originalURL ?? $0.url) })
            }
        }
    }

    private static func url(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func text(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
        }
    }
}

/// `NSItemProvider.loadItem(forTypeIdentifier:options:completionHandler:)`, called through a
/// protocol: the only way to read a property-list item, and deprecated in 27 with no replacement.
private protocol LegacyItemLoading {
    func loadItem(
        forTypeIdentifier typeIdentifier: String, options: [AnyHashable: Any]?,
        completionHandler: NSItemProvider.CompletionHandler?
    )
}

extension NSItemProvider: LegacyItemLoading {}
