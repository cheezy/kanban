import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The review screen through a lost connection: what it keeps showing while
/// offline, and what it asks the server when the connection returns (the
/// design's section 19.4, offline then online on the review screen).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReviewConnectivityTests {
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    @Test("coming back online asks once and shows what changed while offline")
    func cameBackReloads() async throws {
        let server = ReviewServer()
        let connection = ConnectivitySwitch(online: true)
        let model = server.model(following: connection, now: { Self.fetched })
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        try #require(model.canAct)

        server.goOffline()
        connection.set(online: false)
        await waitUntil { model.isOffline }
        await settle()
        #expect(server.asks == 1, "the first online state or going offline asked the server")
        #expect(model.content?.identifier == "W101")
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(model.canAct == false)

        server.answer(try DecisionFixtures.reviewData { $0["summary"] = "Reworked after review." })
        server.comeBack()
        connection.set(online: true)
        await waitUntil { model.content?.summary == "Reworked after review." }
        await settle()

        #expect(server.asks == 2, "coming back did not ask exactly once")
        #expect(model.isOffline == false)
        #expect(model.offlineBanner == nil)
        #expect(model.canAct)
    }

    @Test("coming back to a review someone else decided says it no longer waits")
    func cameBackToADecidedReview() async throws {
        let server = ReviewServer()
        let connection = ConnectivitySwitch(online: true)
        let model = server.model(following: connection, now: { Self.fetched })
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        try #require(model.state == .review)
        try #require(model.canApprove)
        try #require(model.canRequestChanges)
        try #require(model.canOpenOnWeb)
        model.openRequestChanges()
        try #require(model.changesSheet != nil)

        server.goOffline()
        connection.set(online: false)
        await waitUntil { model.isOffline }

        server.answerNotFound()
        server.comeBack()
        connection.set(online: true)
        await waitUntil { model.state == .unavailable }
        await settle()

        #expect(server.asks == 2, "coming back did not ask exactly once")
        #expect(model.canApprove == false, "a review that went can still be approved")
        #expect(model.canRequestChanges == false, "a review that went can still be sent back")
        #expect(model.canOpenOnWeb == false, "a review that went still opens on the web")
        #expect(model.changesSheet == nil, "the Request changes sheet stayed open over a review that went")
    }

    /// Gives an ask that should not set out time to do so, so the count after
    /// it is an upper bound too.
    private func settle() async {
        for _ in 0..<100 { await Task.yield() }
    }
}
