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
}
