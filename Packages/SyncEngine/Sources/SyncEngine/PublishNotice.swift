import Foundation

/// What's worth a notification as a published post moves along: the checks finishing, and the deploy.
/// Drafts still being written never notify; their checks show in the editor.
public enum PublishNotice: String, Sendable, Equatable, CaseIterable {
    case checksPassed
    case checksFailed
    case live
    case deployFailed

    /// The notice for a move from `old` to `new`, or nil. `old` is nil when this post's stage was never
    /// seen, such as on the first check after launch; nothing notifies then, so a reinstall or a
    /// stage read long after the fact doesn't announce old news.
    public static func between(_ old: PublishStatus.Stage?, _ new: PublishStatus.Stage) -> PublishNotice? {
        guard let old, old != new else { return nil }
        switch new {
        case .checksFailing:
            return .checksFailed
        case .readyToMerge:
            return [.drafting, .checksRunning, .checksFailing].contains(old) ? .checksPassed : nil
        case .live:
            return .live
        case .deployFailed:
            return .deployFailed
        case .drafting, .checksRunning, .merged, .deploying, .closed:
            return nil
        }
    }

    /// Still worth checking on: published and not yet live or closed.
    public static func isInFlight(_ stage: PublishStatus.Stage?) -> Bool {
        switch stage {
        case .live, .closed: false
        default: true
        }
    }
}
