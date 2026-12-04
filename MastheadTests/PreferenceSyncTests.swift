import CaptureKit
import Foundation
import Testing
@testable import Masthead

@MainActor
struct PreferenceSyncTests {
    private func defaults() -> UserDefaults {
        let name = "preference-sync-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func iCloudWinsOnLaunchAndLocalOnlyKeysGoUp() {
        let local = defaults()
        local.set(16.0, forKey: Preferences.editorFontSizeKey)
        local.set(true, forKey: "previewPhoneWidth")
        local.set("left", forKey: "sidebar.expandsTags")
        let cloud = FakeCloud(["editorFontSize": 18.0])
        let sync = PreferenceSync(defaults: local, cloud: cloud, center: NotificationCenter())
        sync.start()
        #expect(local.double(forKey: Preferences.editorFontSizeKey) == 18)
        #expect(cloud.values["previewPhoneWidth"] as? Bool == true)
        #expect(cloud.values["sidebar.expandsTags"] == nil)
    }

    @Test("The image size reaches the share extensions, and follows changes")
    func sharesImageSizeWithExtensions() throws {
        let local = defaults()
        let center = NotificationCenter()
        let url = URL.temporaryDirectory.appending(path: "settings-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let sync = PreferenceSync(defaults: local, cloud: FakeCloud([:]), center: center, extensionSettingsURL: url)
        sync.start()
        #expect(CaptureSettings.read(from: url).imageMaxLongEdge == nil, "not set: the default")

        local.set(1600, forKey: Preferences.imageMaxLongEdgeKey)
        center.post(name: UserDefaults.didChangeNotification, object: local)
        #expect(CaptureSettings.read(from: url).imageMaxLongEdge == 1600)
    }

    @Test func changesFlowBothWaysWithoutEchoing() {
        let local = defaults()
        let cloud = FakeCloud([:])
        let center = NotificationCenter()
        let sync = PreferenceSync(defaults: local, cloud: cloud, center: center)
        sync.start()

        local.set(2000, forKey: Preferences.imageMaxLongEdgeKey)
        center.post(name: UserDefaults.didChangeNotification, object: local)
        #expect(cloud.values[Preferences.imageMaxLongEdgeKey] as? Int == 2000)

        cloud.values["previewHomeCard"] = true
        let writes = cloud.writes
        center.post(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud,
                    userInfo: [NSUbiquitousKeyValueStoreChangedKeysKey: ["previewHomeCard"]])
        #expect(local.bool(forKey: "previewHomeCard"))
        center.post(name: UserDefaults.didChangeNotification, object: local)
        #expect(cloud.writes == writes)
    }
}

private final class FakeCloud: UbiquitousStore {
    var values: [String: Any]
    var writes = 0
    init(_ values: [String: Any]) { self.values = values }
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value; writes += 1 }
    func synchronize() -> Bool { true }
}
