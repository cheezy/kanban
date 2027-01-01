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
        /// Holds the next asks, one each, in order.
        var gates: [RequestGate] = []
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

    /// Holds the next ask for the review until the test opens the gate
    /// returned. Each call holds one ask.
    func holdNextAsk() -> RequestGate {
        let gate = RequestGate()
        answers.withLock { $0.gates.append(gate) }
        return gate
    }

    /// A model of review 4812 that asks this server, follows `connection`
    /// and can approve, as a device with a key that Face ID matches.
    /// `pauseBeforeRetry` stands for the wait after a failed reload.
    @MainActor
    func model(
        following connection: ConnectivitySwitch,
        now: @escaping @Sendable () -> Date,
        pauseBeforeRetry: @escaping @Sendable () async -> Void = ReviewModel.tenSeconds
    ) -> ReviewModel {
        let api = api
        return ReviewModel(
            taskID: 4812,
            api: api,
            connectivity: connection.connectivity,
            now: now,
            approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match),
            pauseBeforeRetry: pauseBeforeRetry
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
            },
            hold: { id in
                guard id == Operations.GetMyReview.id else { return }

                let gate = answers.withLock { $0.gates.isEmpty ? nil : $0.gates.removeFirst() }
                await gate?.wait()
            }
        ).client
    }
}
