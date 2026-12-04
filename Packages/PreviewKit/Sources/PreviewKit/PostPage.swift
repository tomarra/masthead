import Foundation
import SiteKit

/// A post as the live site lays it out: a Swift copy of `_layouts/post.html` and `link_post.html`
/// inside the site's `default.html` content area, styled with the site's own CSS.
public struct PostPage: Sendable {
    public let post: Post
    /// The repo path or filename, for the date fallback and permalink.
    public let filename: String

    public init(post: Post, filename: String) {
        self.post = post
        self.filename = filename
    }

    /// The rendered body, as Jekyll's `{{ content }}`.
    public var contentHTML: String {
        HTMLRenderer.render(markdown: Liquid.prepare(post.body))
    }

    /// Jekyll's `date_to_long_string`: `02 December 2017`.
    public var longDate: String {
        guard let date = post.date ?? PostPath(path: filename)?.date else { return "" }
        return String(format: "%02d %@ %d", date.day, Self.months[date.month - 1], date.year)
    }

    /// The layouts' read time: Liquid's `number_of_words` over the rendered HTML, then the site's formula.
    public var readMinutes: Int {
        ReadingStats(markdown: contentHTML).minutes
    }

    public enum Appearance: Sendable { case light, dark }

    /// A complete HTML document for a web view whose base URL is the live site.
    public func document(styles: SiteStyles, appearance: Appearance = .light) -> String {
        let content = contentHTML
        let isLink = post.layout == .linkPost
        let title = escape(post.title ?? "")
        let minutes = ReadingStats(markdown: content).minutes

        var body = ""
        if post.layout == .micro {
            // _layouts/micro.html: the note in full, then its date as the permalink.
            body += """
            <div class="container">
              <article class="post post--micro">
                <div class="post__content">\(content)</div>
                <div class="post__meta"><a class="post__permalink"><time class="post__date">\(longDate)</time></a></div>

            """
            if !post.tags.isEmpty {
                let tags = post.tags.map { "<a href=\"/tags/#\(escapeAttribute($0))\" class=\"post__tag\">\(escape($0))</a>" }
                body += "    <div class=\"post__bottom\"><div class=\"post__tags\">\(tags.joined(separator: " "))</div></div>\n"
            }
            body += "  </article>\n</div>\n"
            return wrap(body, styles: styles, appearance: appearance)
        }
        if !isLink, let image = post.image, !image.isEmpty {
            body += """
            <div class="container"><div class="row"><div class="col col-12"><div class="post-image">
            <img src="/images/posts/\(escapeAttribute(image))" alt="\(escapeAttribute(post.title ?? ""))" />
            </div></div></div></div>

            """
        }
        body += """
        <div class="container">
          <div class="post__info">
            <h1 class="post__title">\(isLink ? "🔗 " : "")\(title)</h1>
            <div class="post__meta">
              <time class="post__date">\(longDate)</time> – <span class="post__minutes">\(minutes) min read</span>
            </div>
          </div>
          <article class="post">
            <div class="post__content">\(content)</div>

        """
        if isLink, let url = post.linkURL {
            body += "    <div class=\"article__meta\"><a href=\"\(escapeAttribute(url))\">Original Link</a></div>\n"
        }
        if !post.tags.isEmpty {
            let tags = post.tags.map { "<a href=\"/tags/#\(escapeAttribute($0))\" class=\"post__tag\">\(escape($0))</a>" }
            body += "    <div class=\"post__bottom\"><div class=\"post__tags\">\(tags.joined(separator: " "))</div></div>\n"
        }
        body += "  </article>\n</div>\n"
        return wrap(body, styles: styles, appearance: appearance)
    }

    /// The post as the home page lists it: a Swift copy of `_includes/article-content.html` inside
    /// `index.html`'s container. A post shows its `description`, a link post its text, a note in full.
    public func homeCardDocument(styles: SiteStyles, appearance: Appearance = .light) -> String {
        let content = contentHTML
        let title = escape(post.title ?? "")
        var inner = ""
        switch post.layout {
        case .post:
            inner += "<h2 class=\"article__title\"><a>\(title) <i class=\"fa-solid fa-arrow-right\"></i></a></h2>\n"
        case .linkPost:
            let href = post.linkURL.map { " href=\"\(escapeAttribute($0))\"" } ?? ""
            inner += "<h2 class=\"article__title\"><a\(href)>🔗 \(title) <i class=\"fa-solid fa-arrow-right\"></i></a></h2>\n"
        case .micro:
            inner += "<div class=\"article__excerpt\">\(content)</div>\n"
        default:
            break
        }
        inner += "<div class=\"article__meta\">"
        if post.layout == .micro {
            inner += "<a><time class=\"article__date\">\(longDate)</time></a>"
        } else {
            inner += "<time class=\"article__date\">\(longDate)</time>"
        }
        if post.layout == .post {
            inner += " – <span class=\"article__minutes\">\(ReadingStats(markdown: content).minutes) min read</span>"
        }
        inner += "</div>\n"
        switch post.layout {
        // Jekyll prints the description as is, so HTML in it renders, as it does on the site.
        case .post: inner += "<div class=\"article__excerpt\">\(post.description ?? "")</div>\n"
        case .linkPost: inner += "<div class=\"article__excerpt\">\(content)</div>\n"
        default: break
        }
        if post.layout == .linkPost {
            let href = post.linkURL.map { " href=\"\(escapeAttribute($0))\"" } ?? ""
            inner += "<div class=\"article__meta\"><a\(href)>Original Link</a> | <a>Permalink</a></div>\n"
        }
        inner += "<div class=\"article__bottom\">"
        if !post.tags.isEmpty {
            let tags = post.tags.map { "<a href=\"/tags/index.html#\(escapeAttribute($0))\" class=\"article__tag\">\(escape($0))</a>" }
            inner += "<div class=\"article-tags__box\">\(tags.joined(separator: " "))</div>"
        }
        inner += "</div>\n"
        let body = """
        <div class="container">
          <div class="row">
            <div class="article col col-8 push-2 col-d-12 push-d-0">
              <div class="article__inner">
                <div class="article__content">
        \(inner)        </div>
              </div>
            </div>
          </div>
        </div>

        """
        return wrap(body, styles: styles, appearance: appearance)
    }

    /// The page around a layout's body: fonts, the site's CSS, the preview's additions.
    private func wrap(_ body: String, styles: SiteStyles, appearance: Appearance) -> String {
        let dark = appearance == .dark ? " dark class=\"dark-mode\"" : ""
        let fonts = styles.fontStylesheets.map { "<link rel=\"stylesheet\" href=\"\(escapeAttribute($0))\">" }.joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html lang="en"\(dark)>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(fonts)
        <style>\(styles.css)</style>
        <style>\(Self.previewCSS)</style>
        </head>
        <body>
        <main class="content" aria-label="Content">
        \(body)</main>
        </body>
        </html>
        """
    }

    /// Additions for the preview only: Liquid placeholder chips.
    static let previewCSS = """
    .masthead-liquid { font: 12px ui-monospace, monospace; color: #555; background: #e4e4e8;
      border-radius: 4px; padding: 1px 5px; white-space: nowrap; }
    .dark-mode .masthead-liquid { color: #ccc; background: #333640; }
    """

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August",
                         "September", "October", "November", "December"]
}
