import SwiftUI
import WebKit

/// Shows a `PostPage` document. Relative URLs (images, tags) resolve against the live site;
/// tapping a link opens it in the browser instead of navigating the preview.
public struct PreviewView: View {
    let html: String
    let baseURL: URL
    let localImages: [String: URL]

    /// `localImages` maps `images/posts/` filenames to files on this device, for a draft's images
    /// that aren't on the site yet.
    public init(html: String, baseURL: URL = URL(string: "https://tomarra.com/")!, localImages: [String: URL] = [:]) {
        self.html = html
        self.baseURL = baseURL
        self.localImages = localImages
    }

    public var body: some View {
        WebView(html: LocalImages.rewrite(html, filenames: localImages.keys), baseURL: baseURL, localImages: localImages)
    }
}

/// Serves a draft's images from disk through a custom scheme, since the site doesn't have them yet.
enum LocalImages {
    static let scheme = "masthead-image"

    /// Points `src="/images/posts/<name>"` (and `href`, single quotes) at the local scheme for each name.
    static func rewrite(_ html: String, filenames: some Collection<String>) -> String {
        var html = html
        for name in filenames {
            for quote in ["\"", "'"] {
                html = html.replacingOccurrences(of: "\(quote)/images/posts/\(name)\(quote)",
                                                 with: "\(quote)\(scheme)://local/\(name)\(quote)")
            }
        }
        return html
    }
}

@MainActor
final class LocalImageHandler: NSObject, WKURLSchemeHandler {
    var files: [String: URL] = [:]

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = files[url.lastPathComponent],
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: "image/webp", expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

@MainActor
final class PreviewCoordinator: NSObject, WKNavigationDelegate {
    var lastHTML: String?
    let images = LocalImageHandler()

    func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(images, forURLScheme: LocalImages.scheme)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        return view
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        await UIApplication.shared.open(url)
        #endif
        return .cancel
    }

    /// Where the page was scrolled before a reload, restored once the new page loads.
    private var pendingScroll: Double?

    func load(_ html: String, baseURL: URL, into webView: WKWebView) {
        guard html != lastHTML else { return }
        let isReload = lastHTML != nil
        lastHTML = html
        guard isReload else {
            webView.loadHTMLString(html, baseURL: baseURL)
            return
        }
        // Editing reloads the page often; keep the reader's place.
        Task {
            pendingScroll = try? await webView.evaluateJavaScript("window.scrollY") as? Double
            guard html == lastHTML else { return }
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let y = pendingScroll, y > 0 else { return }
        pendingScroll = nil
        webView.evaluateJavaScript("window.scrollTo(0, \(y))")
    }
}

#if os(macOS)
private struct WebView: NSViewRepresentable {
    let html: String
    let baseURL: URL
    let localImages: [String: URL]

    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeWebView()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.images.files = localImages
        context.coordinator.load(html, baseURL: baseURL, into: view)
    }
}
#else
private struct WebView: UIViewRepresentable {
    let html: String
    let baseURL: URL
    let localImages: [String: URL]

    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let view = context.coordinator.makeWebView()
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.images.files = localImages
        context.coordinator.load(html, baseURL: baseURL, into: view)
    }
}
#endif
