import CaptureKit
import Foundation

/// iCloud key-value storage, or a stand-in for tests.
protocol UbiquitousStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: UbiquitousStore {}

/// Keeps the preferences below the same on every device signed in to the same iCloud account.
/// Views keep reading `UserDefaults` (`@AppStorage`); this copies changes both ways. On launch,
/// iCloud's value wins for a key it has, and a key only this device has is sent up.
@MainActor
final class PreferenceSync {
    /// Per-device things (window layout, sidebar folds, the selected section) stay local.
    static let keys = [
        Preferences.editorFontSizeKey,
        Preferences.imageMaxLongEdgeKey,
        "showsPreviewBeside",
        "previewPhoneWidth",
        "previewHomeCard",
        "postSort",
    ]

    static let shared = PreferenceSync(defaults: .standard, cloud: NSUbiquitousKeyValueStore.default,
                                       extensionSettingsURL: CaptureSettings.sharedURL())

    private let defaults: UserDefaults
    private let cloud: any UbiquitousStore
    private let center: NotificationCenter
    private var observers: [any NSObjectProtocol] = []
    /// Set while copying iCloud's values in, so those writes aren't sent straight back.
    private var applying = false

    init(defaults: UserDefaults, cloud: any UbiquitousStore, center: NotificationCenter = .default, extensionSettingsURL: URL? = nil) {
        self.defaults = defaults
        self.cloud = cloud
        self.center = center
        self.extensionSettingsURL = extensionSettingsURL
    }

    func start() {
        guard observers.isEmpty else { return }
        cloud.synchronize()
        pull(Self.keys)
        push()
        shareWithExtensions()
        observers.append(center.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                            object: cloud, queue: .main) { [weak self] note in
            let changed = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { self?.pull(changed ?? Self.keys) }
        })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.push()
                self?.shareWithExtensions()
            }
        })
    }

    /// Where the extensions read the settings they need; nil when not entitled to the App Group.
    private let extensionSettingsURL: URL?
    private var sharedSettings: CaptureSettings?

    /// Copies what the share extensions need (the image size) to the App Group, when it changed.
    func shareWithExtensions() {
        guard let url = extensionSettingsURL else { return }
        let stored = defaults.integer(forKey: Preferences.imageMaxLongEdgeKey)
        let settings = CaptureSettings(imageMaxLongEdge: stored > 0 ? stored : nil)
        guard settings != sharedSettings else { return }
        do {
            try settings.write(to: url)
            sharedSettings = settings
        } catch {
            // The next change tries again.
        }
    }

    /// iCloud → this device, for `keys` iCloud has a value for.
    func pull(_ keys: [String]) {
        applying = true
        defer { applying = false }
        for key in keys where Self.keys.contains(key) {
            guard let value = cloud.object(forKey: key), !Self.same(value, defaults.object(forKey: key)) else { continue }
            defaults.set(value, forKey: key)
        }
    }

    /// This device → iCloud, for synced keys whose value differs.
    func push() {
        guard !applying else { return }
        var changed = false
        for key in Self.keys {
            let value = defaults.object(forKey: key)
            guard !Self.same(value, cloud.object(forKey: key)) else { continue }
            cloud.set(value, forKey: key)
            changed = true
        }
        if changed { cloud.synchronize() }
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a as NSObject, b as NSObject): a.isEqual(b)
        default: false
        }
    }
}
