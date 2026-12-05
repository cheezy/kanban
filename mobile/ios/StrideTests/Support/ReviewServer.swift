import Foundation
import os

@testable import Stride
@testable import StrideKit

/// A stand-in server for one review that a test takes offline, brings back
/// and gives a new answer.
final class ReviewServer: Sendable {
    private struct Answers {
        var isOffline = false
        var review: Data?
        var isGone = false
        var asks = 0
    }

    private let answers = OSAllocatedUnfairLock(initialState: Answers())

    /// How many times the review was asked for.
    var asks: Int { answers.withLock { $0.asks } }

    func goOffline() {
        answers.withLock { $0.isOffline = true }
    }

    func comeBack() {
        answers.withLock { $0.isOffline = false }
    }

    /// Answers the next asks with `review`, also after `answerNotFound()`.
    func answer(_ review: Data) {
        answers.withLock {
            $0.review = review
            $0.isGone = false
        }
    }

    /// Answers the next asks with a 404, as for a review decided elsewhere.
    func answerNotFound() {
        answers.withLock { $0.isGone = true }
    }

    /// A model of review 4812 that asks this server, follows `connection`
    /// and can approve, as a device with a key that Face ID matches.
    @MainActor
    func model(following connection: ConnectivitySwitch, now: @escaping @Sendable () -> Date) -> ReviewModel {
        let api = api
        return ReviewModel(
            taskID: 4812,
            api: api,
            connectivity: connection.connectivity,
            now: now,
            approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match)
        )
    }

    /// The API this server answers: the fixtures, but for the review.
    var api: any StrideAPI {
        let answers = answers
        return FixtureAPI(
            isOffline: { answers.withLock { $0.isOffline } },
            answering: { id in
                guard id == Operations.GetMyReview.id else { return nil }

                return answers.withLock { $0.isGone ? Data(#"{"error": "Not Found"}"#.utf8) : $0.review }
            },
            status: { id in
                guard id == Operations.GetMyReview.id else { return nil }

                return answers.withLock { $0.isGone ? 404 : nil }
            },
            onRequest: { id, _, _ in
                guard id == Operations.GetMyReview.id else { return }

                answers.withLock { $0.asks += 1 }
            }
        ).client
    }
}
