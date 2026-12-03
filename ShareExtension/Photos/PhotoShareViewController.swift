import SwiftUI
import UniformTypeIdentifiers

/// The share extension's principal class (`NSExtensionPrincipalClass`). It hosts `PhotoShareView`
/// and ends the request when the composer saves or cancels. No network, Keychain or GitHub here:
/// the capture waits in the App Group until the app picks it up.
#if os(iOS)
import UIKit

final class PhotoShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = PhotoShareModel()
        model.finish = { [weak self] saved in self?.end(saved: saved) }
        let host = UIHostingController(rootView: PhotoShareView(model: model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        let providers = Self.imageProviders(extensionContext)
        Task { await model.load(providers) }
    }

    private func end(saved: Bool) {
        if saved {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }
}
#else
import AppKit

final class PhotoShareViewController: NSViewController {
    private let model = PhotoShareModel()

    override func loadView() {
        model.finish = { [weak self] saved in self?.end(saved: saved) }
        let host = NSHostingView(rootView: PhotoShareView(model: model))
        view = host
        preferredContentSize = NSSize(width: 480, height: 560)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let providers = Self.imageProviders(extensionContext)
        Task { await model.load(providers) }
    }

    private func end(saved: Bool) {
        if saved {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }
}
#endif

extension PhotoShareViewController {
    /// Every shared attachment that's an image, in the order shared.
    static func imageProviders(_ context: NSExtensionContext?) -> [NSItemProvider] {
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        return items.flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
    }
}
