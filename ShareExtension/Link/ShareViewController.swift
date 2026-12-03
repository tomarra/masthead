import CaptureKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if os(macOS)
typealias PlatformViewController = NSViewController
#else
typealias PlatformViewController = UIViewController
#endif

/// The extension's principal class (`NSExtensionPrincipalClass`). It hosts `LinkComposerView`
/// and closes the request. No network, no Keychain: the capture goes to the App Group container.
final class ShareViewController: PlatformViewController {
    private lazy var model = LinkShareModel(
        store: .shared(),
        close: { [weak self] cancelled in self?.close(cancelled: cancelled) },
        open: { [weak self] url in await self?.openInApp(url) }
    )

    #if os(macOS)
    // No nib: the view is SwiftUI.
    override func loadView() {
        let hosting = NSHostingView(rootView: LinkComposerView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 480, height: 520)
        view = hosting
        preferredContentSize = hosting.frame.size
    }
    #endif

    override func viewDidLoad() {
        super.viewDidLoad()
        #if os(iOS)
        let hosting = UIHostingController(rootView: LinkComposerView(model: model))
        addChild(hosting)
        hosting.view.frame = view.bounds
        hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hosting.view)
        hosting.didMove(toParent: self)
        #endif
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await model.load(items) }
    }

    private func close(cancelled: Bool) {
        if cancelled {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        } else {
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// Opens a `masthead://` link. The capture is already saved, so if this fails the app still
    /// imports it the next time it comes to the foreground.
    private func openInApp(_ url: URL) async {
        let opened = await withCheckedContinuation { continuation in
            if let context = extensionContext {
                context.open(url) { continuation.resume(returning: $0) }
            } else {
                continuation.resume(returning: false)
            }
        }
        guard !opened else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        openThroughApplication(url)
        #endif
    }

    #if os(iOS)
    /// iOS opens URLs from `NSExtensionContext` only for widgets, and `UIApplication.open` is
    /// marked unavailable to extensions. The extension process's own `UIApplication` still opens
    /// URLs, so find it on the responder chain and call `open(_:options:completionHandler:)`.
    private func openThroughApplication(_ url: URL) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current is UIApplication, current.responds(to: selector), let method = current.method(for: selector) {
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                unsafeBitCast(method, to: Open.self)(current, selector, url as NSURL, NSDictionary(), nil)
                return
            }
            responder = current.next
        }
    }
    #endif
}
