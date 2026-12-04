import Foundation
import FoundationModels

/// Alt text suggested from the image by the on-device model (Apple Intelligence). Only a suggestion:
/// it goes in the field for you to edit, and nothing leaves the device.
enum AltTextSuggester {
    /// The model is on, downloaded, and can look at images.
    static var isAvailable: Bool {
        let model = SystemLanguageModel.default
        return model.isAvailable && model.capabilities.contains(.vision)
    }

    /// One short sentence describing the picture, for screen readers. Reads the converted WebP, which
    /// has no location or camera data.
    static func suggest(for imageURL: URL) async throws -> String {
        let session = LanguageModelSession(instructions: """
            You write alt text for photos and screenshots on a personal blog about triathlon, running, \
            technology and life. Describe what the image shows for someone who can't see it, in one plain \
            sentence of at most 15 words. Mention any text that matters. Don't start with "Image of", \
            "Photo of" or "A picture of". Don't guess names. Reply with the alt text only.
            """)
        let response = try await session.respond {
            "Write alt text for this image."
            Attachment(imageURL: imageURL)
        }
        return clean(response.content)
    }

    /// The reply as alt text: one line, no wrapping quotes, no trailing period (the site's alt text has none).
    static func clean(_ reply: String) -> String {
        var text = reply.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        for (open, close) in [("\"", "\""), ("“", "”"), ("'", "'")] where text.hasPrefix(open) && text.hasSuffix(close) && text.count > 1 {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if text.lowercased().hasPrefix("alt text:") { text = String(text.dropFirst(9)).trimmingCharacters(in: .whitespaces) }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
