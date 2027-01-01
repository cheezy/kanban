import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// A review loaded online, with a follower of the connection, as the review's
/// screen has one.
@MainActor
struct FollowedReview {
    /// When the review says it was fetched, each time.
    nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    let server = ReviewServer()
    let connection = ConnectivitySwitch(online: true)
    let model: ReviewModel
    private let observing: Task<Void, Never>

    init(
        pauseBeforeRetry: @escaping @Sendable () async -> Void = ReviewModel.tenSeconds,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let connection = connection
        let model = server.model(
            following: connection,
            now: { Self.fetched },
            pauseBeforeRetry: pauseBeforeRetry
        )
        self.model = model
        await model.load()
        observing = Task { await model.observe() }
        await waitUntil(sourceLocation: sourceLocation) { connection.isListening }
        await settle()
        try #require(model.canApprove, sourceLocation: sourceLocation)
        try #require(model.canRequestChanges, sourceLocation: sourceLocation)
    }

    func lose(sourceLocation: SourceLocation = #_sourceLocation) async {
        connection.set(online: false)
        await waitUntil(sourceLocation: sourceLocation) { model.isOnline == false }
    }

    func comeBack(sourceLocation: SourceLocation = #_sourceLocation) async {
        connection.set(online: true)
        await waitUntil(sourceLocation: sourceLocation) { model.isOnline }
    }

    func stop() {
        observing.cancel()
    }

    /// Ends the follower, as a screen that covers the review does.
    func stopFollowing() async {
        stop()
        await observing.value
    }

    /// Every way to decide is off, for a state where the review shown may be
    /// an old one.
    func expectNoDecision(_ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(model.canApprove == false, comment, sourceLocation: sourceLocation)
        #expect(model.canRequestChanges == false, comment, sourceLocation: sourceLocation)
        let shortcuts = model.shortcuts(keys: .unqueued) {}
        #expect(shortcuts?.canApprove == false, comment, sourceLocation: sourceLocation)
        #expect(shortcuts?.canRequestChanges == false, comment, sourceLocation: sourceLocation)
    }

    func expectDecisions(_ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(model.canApprove, comment, sourceLocation: sourceLocation)
        #expect(model.canRequestChanges, comment, sourceLocation: sourceLocation)
        #expect(model.offlineBanner == nil, comment, sourceLocation: sourceLocation)
    }
}
