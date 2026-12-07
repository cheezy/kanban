import Foundation
import Testing

@testable import StrideKit

/// Reading back what the promote tests sent to the Boards promote endpoint.
extension HeardRequests {
    /// One promote's body: the task ids and goal ids, each nil when the key
    /// was left out, and the switch.
    struct Promote: Sendable {
        let ids: [Int]?
        let goalIDs: [Int]?
        let needsReview: Bool
    }

    /// Records a request heard through `FixtureAPI`'s `onSend`.
    func hear(_ operationID: String, _ body: Data?) {
        hear(operationID, key: nil, body: body)
    }

    /// How many requests of the operation were heard.
    func count(of operation: String) -> Int {
        operations.count(where: { $0 == operation })
    }

    /// The promote bodies sent, in order.
    func promotes(sourceLocation: SourceLocation = #_sourceLocation) throws -> [Promote] {
        try bodies(of: Operations.PromoteMyBoardTasks.id).map { body in
            let data = try #require(body, sourceLocation: sourceLocation)
            let json = try #require(
                try JSONSerialization.jsonObject(with: data) as? [String: Any],
                sourceLocation: sourceLocation
            )
            let needsReview = try #require(json["needs_review"] as? Bool, sourceLocation: sourceLocation)
            return Promote(
                ids: json["task_ids"] as? [Int],
                goalIDs: json["goal_ids"] as? [Int],
                needsReview: needsReview
            )
        }
    }
}
