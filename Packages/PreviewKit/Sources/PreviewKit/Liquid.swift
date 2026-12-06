import Foundation

/// The preview's tiny Liquid. `{{site.baseurl}}` becomes the empty string, as on the live site;
/// any other tag is shown as a gray placeholder chip instead of being evaluated.
public enum Liquid {
    public static func resolveBaseURL(in text: String) -> String {
        text.replacing(/\{\{\s*site\.baseurl\s*\}\}/, with: "")
    }

    /// Run before markdown parsing, as Jekyll does.
    public static func prepare(_ markdown: String) -> String {
        // A tag may span lines, as `{% include x.html\n  arg="y" %}` does.
        resolveBaseURL(in: markdown).replacing(/\{\{.*?\}\}|\{%.*?%\}/.dotMatchesNewlines()) { match in
            "<span class=\"masthead-liquid\">\(escape(String(match.output)))</span>"
        }
    }
}
