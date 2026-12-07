#if DEBUG
import Foundation
import os
import StrideKit

/// Stands in for the server's review queue under
/// `-StrideStubReviewWorkspace last`: the queue holds only the fixtures'
/// first review until a decision on it is sent, approved or changes
/// requested, and is empty from then on, as the server's queue is once the
/// last review is decided. The fixtures alone keep every review in the queue
/// after a decision.
nonisolated final class StubLastReviewQueue: Sendable {
    private let isDecided = OSAllocatedUnfairLock(initialState: false)

    /// The queue's body while it holds the one review, or nil when the
    /// fixture cannot be read.
    private let only: Data?

    init() {
        only = (try? FixtureAPI.reviewQueueOfOne)?[Operations.ListMyReviews.id]
    }

    /// Takes a request the client sends: a decision empties the queue; any
    /// other operation changes nothing.
    func receive(_ operationID: String) {
        guard operationID == Operations.ApproveMyReview.id || operationID == Operations.RequestMyReviewChanges.id
        else { return }

        isDecided.withLock { $0 = true }
    }

    /// The queue's body: the one review, or none once it was decided; nil
    /// for any other operation.
    func answer(_ operationID: String) -> Data? {
        guard operationID == Operations.ListMyReviews.id else { return nil }

        return isDecided.withLock { $0 } ? FixtureAPI.emptyReviewQueue[operationID] : only
    }
}
#endif
