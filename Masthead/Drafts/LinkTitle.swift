import Foundation
import LinkPresentation

/// A page's title, for a new link post whose link was just pasted or typed.
enum LinkTitle {
    /// The title LinkPresentation finds in the page's metadata, or nil after a few seconds without one.
    @MainActor
    static func fetch(_ url: URL) async -> String? {
        let provider = LPMetadataProvider()
        provider.timeout = 8
        provider.shouldFetchSubresources = false
        guard let metadata = try? await provider.startFetchingMetadata(for: url) else { return nil }
        let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }
}
