import Foundation
import GitHubKit
import Testing
@testable import SyncEngine

@Suite("Publish notices")
struct PublishNoticeTests {
    @Test func checksFinishing() {
        #expect(PublishNotice.between(.checksRunning, .readyToMerge) == .checksPassed)
        #expect(PublishNotice.between(.checksFailing, .readyToMerge) == .checksPassed)
        #expect(PublishNotice.between(.checksRunning, .checksFailing) == .checksFailed)
        #expect(PublishNotice.between(.readyToMerge, .checksFailing) == .checksFailed)
    }

    @Test func deploying() {
        #expect(PublishNotice.between(.deploying, .live) == .live)
        #expect(PublishNotice.between(.merged, .live) == .live)
        #expect(PublishNotice.between(.deploying, .deployFailed) == .deployFailed)
    }

    @Test func quietOtherwise() {
        // Never seen before, unchanged, or a step nobody waits on.
        #expect(PublishNotice.between(nil, .live) == nil)
        #expect(PublishNotice.between(.live, .live) == nil)
        #expect(PublishNotice.between(.readyToMerge, .merged) == nil)
        #expect(PublishNotice.between(.merged, .deploying) == nil)
        #expect(PublishNotice.between(.drafting, .checksRunning) == nil)
        // Back to ready after a merge isn't "checks passed".
        #expect(PublishNotice.between(.merged, .readyToMerge) == nil)
    }

    @Test func inFlight() {
        #expect(PublishNotice.isInFlight(nil))
        #expect(PublishNotice.isInFlight(.deploying))
        #expect(!PublishNotice.isInFlight(.live))
        #expect(!PublishNotice.isInFlight(.closed))
    }

    static func status(_ stage: PublishStatus.Stage, mergedAt: Date?) -> PublishStatus {
        let pr = PullRequest(number: 101, nodeID: "PR_101", htmlURL: URL(string: "https://github.com/pr/101")!, title: "feat: Race Day",
                             state: mergedAt == nil ? .open : .merged, isDraft: false, headRef: "post/x", headSHA: "abc",
                             baseRef: "main", mergedAt: mergedAt)
        return PublishStatus(pullRequest: pr, checks: [], spelling: [], buildErrors: [], deploy: nil, isLive: false,
                             stage: stage, isReadyForReview: true)
    }

    @Test("A merged post's deploy is watched for six hours, then left alone whatever it did")
    func deployWatchWindow() {
        let now = Date(timeIntervalSince1970: 1_796_245_200)
        #expect(PublishNotice.isInFlight(nil, now: now), "never read: read once")
        #expect(PublishNotice.isInFlight(Self.status(.deployFailed, mergedAt: now - 60 * 60), now: now))
        #expect(!PublishNotice.isInFlight(Self.status(.deployFailed, mergedAt: now - 7 * 60 * 60), now: now))
        #expect(!PublishNotice.isInFlight(Self.status(.merged, mergedAt: now - 7 * 60 * 60), now: now))
        #expect(!PublishNotice.isInFlight(Self.status(.live, mergedAt: now - 60), now: now))
        // Not merged yet: still in flight, however long the checks have been failing.
        #expect(PublishNotice.isInFlight(Self.status(.checksFailing, mergedAt: nil), now: now))
    }
}
