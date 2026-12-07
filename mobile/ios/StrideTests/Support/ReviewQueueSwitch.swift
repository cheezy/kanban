import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The review queue a test changes between loads, as the server's changes
/// after a decision: it answers `listMyReviews` with the fixture's reviews
/// it holds, and a test empties or refills it (W3035). Hand `answer(_:)` to
/// `FixtureAPI(answering:)`.
@MainActor
final class ReviewQueueSwitch: Sendable {
    private let body: OSAllocatedUnfairLock<Data?>

    /// A queue holding the fixture's reviews `taskIDs` names.
    init(holding taskIDs: Set<Int>, sourceLocation: SourceLocation = #_sourceLocation) throws {
        body = OSAllocatedUnfairLock(initialState: try Self.queue(of: taskIDs, sourceLocation: sourceLocation))
    }

    /// Holds only the fixture's reviews `taskIDs` names from now on.
    func hold(_ taskIDs: Set<Int>, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let queue = try Self.queue(of: taskIDs, sourceLocation: sourceLocation)
        body.withLock { $0 = queue }
    }

    /// Holds no review from now on, as the fixtures' empty queue answers.
    func empty(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let empty = try #require(FixtureAPI.emptyReviewQueue[Operations.ListMyReviews.id], sourceLocation: sourceLocation)
        body.withLock { $0 = empty }
    }

    /// The queue's body for `listMyReviews`, nil for any other operation.
    nonisolated func answer(_ operationID: String) -> Data? {
        operationID == Operations.ListMyReviews.id ? body.withLock { $0 } : nil
    }

    /// The `listMyReviews` fixture with only the reviews `taskIDs` names.
    private static func queue(of taskIDs: Set<Int>, sourceLocation: SourceLocation) throws -> Data {
        let queue = try DecisionFixtures.reviewsData { items in
            items = items.filter { item in (item["task_id"] as? Int).map(taskIDs.contains) ?? false }
        }
        let root = try #require(try JSONSerialization.jsonObject(with: queue) as? [String: Any], sourceLocation: sourceLocation)
        let held = try #require(root["data"] as? [[String: Any]], sourceLocation: sourceLocation)
        try #require(held.count == taskIDs.count, "the fixture lacks a review of \(taskIDs)", sourceLocation: sourceLocation)
        return queue
    }
}
