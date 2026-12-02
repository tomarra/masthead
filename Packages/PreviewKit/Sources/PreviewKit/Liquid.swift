import Foundation

/// The preview's tiny Liquid: `{{site.baseurl}}` becomes the empty string; nothing else is evaluated.
public enum Liquid {
    public static func resolveBaseURL(in text: String) -> String {
        text.replacing(/\{\{\s*site\.baseurl\s*\}\}/, with: "")
    }
}
