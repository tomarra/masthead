import CaptureKit
import Foundation
import SyncEngine
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

/// Local notifications as published posts move along: "Checks passed", "Checks failed", "Live on
/// tomarra.com" and "Deploy failed". There's no server, so the app polls: every couple of minutes
/// while it's open, and on iOS in background app refresh too.
@MainActor
final class PublishNotifier: NSObject {
    /// The background refresh task, also listed under BGTaskSchedulerPermittedIdentifiers in Info.plist.
    static let refreshTaskID = "com.tomarra.masthead.publish-refresh"
    /// How often the app checks on in-flight posts while it's open.
    static let foregroundInterval: Duration = .seconds(120)

    private let defaults: UserDefaults
    private let center: UNUserNotificationCenter?
    /// A notification was tapped: the app opens that draft.
    var open: ((MastheadLink) -> Void)?

    /// The last stage seen for each draft, kept across launches so a background check (often a fresh
    /// process) knows what changed.
    private var stages: [String: String] {
        get { defaults.dictionary(forKey: Self.stagesKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Self.stagesKey) }
    }
    private static let stagesKey = "publishNotifier.stages"

    init(defaults: UserDefaults = .standard, center: UNUserNotificationCenter? = .current()) {
        self.defaults = defaults
        self.center = center
        super.init()
        center?.delegate = self
    }

    /// Asks once, when the first post is published from here: notifications only matter after that.
    func requestAuthorization() {
        center?.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// A status read for a draft: notifies when its stage moved somewhere worth knowing about.
    func observe(_ draft: Draft, _ status: PublishStatus) {
        let key = draft.id.uuidString
        let old = stages[key].flatMap(PublishStatus.Stage.init(rawValue:))
        // Only posts published from here notify; a draft PR's checks show in the editor.
        if draft.publishing != nil, let notice = PublishNotice.between(old, status.stage) {
            post(notice, for: draft, status: status)
        }
        stages[key] = status.stage.rawValue
    }

    /// Forgets drafts that are gone, so the record doesn't grow forever.
    func prune(keeping ids: Set<Draft.ID>) {
        let keys = Set(ids.map(\.uuidString))
        stages = stages.filter { keys.contains($0.key) }
    }

    private func post(_ notice: PublishNotice, for draft: Draft, status: PublishStatus) {
        guard let center else { return }
        let title = draft.displayTitle.map { "“\($0)”" } ?? "Your post"
        let content = UNMutableNotificationContent()
        switch notice {
        case .checksPassed:
            content.title = "Checks passed"
            content.body = status.isMerged || draft.publishing?.mergeWhenGreen == true
                ? "\(title) passed its checks and is merging." : "\(title) is ready to merge."
        case .checksFailed:
            let names = status.failingChecks.map(\.name).joined(separator: ", ")
            content.title = "Checks failed"
            content.body = names.isEmpty ? "\(title) has a failing check." : "\(title): \(names)."
        case .live:
            content.title = "Live on tomarra.com"
            content.body = "\(title) is published."
        case .deployFailed:
            content.title = "Deploy failed"
            content.body = "\(title) merged, but the site didn't deploy."
        }
        content.sound = .default
        content.userInfo = ["link": MastheadLink.draft(draft.id).url.absoluteString]
        // One notification per draft and kind, so a retry replaces rather than stacks.
        let request = UNNotificationRequest(identifier: "\(draft.id.uuidString).\(notice.rawValue)", content: content, trigger: nil)
        center.add(request)
    }

    // MARK: Background refresh (iOS)

    #if os(iOS)
    /// Asks iOS for a background refresh while a post is still on its way to live. iOS decides when;
    /// it's often minutes, sometimes longer.
    func scheduleRefresh(inFlight: Bool) {
        guard inFlight else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 5 * 60)
        BGTaskScheduler.shared.submitTaskRequest(request) { _ in }
    }
    #endif
}

extension PublishNotifier: UNUserNotificationCenterDelegate {
    /// Shown while the app is open too: the Publish screen may be in another window or tab.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let string = response.notification.request.content.userInfo["link"] as? String,
              let url = URL(string: string), let link = MastheadLink(url: url) else { return }
        await MainActor.run { open?(link) }
    }
}
