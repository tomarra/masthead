import SwiftUI
import WebKit

/// Shows a `PostPage` document. Relative URLs (images, tags) resolve against the live site;
/// tapping a link opens it in the browser instead of navigating the preview.
public struct PreviewView: View {
    let html: String
    let baseURL: URL

    public init(html: String, baseURL: URL = URL(string: "https://tomarra.com/")!) {
        self.html = html
        self.baseURL = baseURL
    }

    public var body: some View {
        WebView(html: html, baseURL: baseURL)
    }
}

@MainActor
final class PreviewCoordinator: NSObject, WKNavigationDelegate {
    var lastHTML: String?

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        await UIApplication.shared.open(url)
        #endif
        return .cancel
    }

    func load(_ html: String, baseURL: URL, into webView: WKWebView) {
        guard html != lastHTML else { return }
        lastHTML = html
        webView.loadHTMLString(html, baseURL: baseURL)
    }
}

#if os(macOS)
private struct WebView: NSViewRepresentable {
    let html: String
    let baseURL: URL

    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.load(html, baseURL: baseURL, into: view)
    }
}
#else
private struct WebView: UIViewRepresentable {
    let html: String
    let baseURL: URL

    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.load(html, baseURL: baseURL, into: view)
    }
}
#endif
