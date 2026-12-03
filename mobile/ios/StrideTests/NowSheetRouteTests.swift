import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// A Now card's reply or hook attempt, which the shell presents outside the
/// layout switch so a fold keeps it open, closes on a route as the Request
/// changes sheet does, stays while a reply is on its way, and turns the
/// review shortcuts off while it shows (W2974 review).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NowSheetRouteTests {
    private nonisolated static let comment = Operations.CommentOnMyTask.id

    @Test("a route closes a reply that is not on its way")
    func routeClosesTheReply() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        _ = try await Self.openedReply(on: router)

        _ = router.open(destination: .tab(.review))

        #expect(router.nowActions.sheet == nil)
    }

    @Test("a route opened while a reply is on its way keeps the sheet until it lands")
    func routeKeepsASendingReply() async throws {
        let gate = RequestGate()
        let router = AppRouter(api: FixtureAPI(hold: { id in if id == Self.comment { await gate.wait() } }).client)
        let reply = try await Self.openedReply(on: router)
        reply.text = "Keep the old column for now."

        let sending = Task { await router.nowActions.send(reply) }
        await gate.untilHeld()
        _ = router.open(destination: .tab(.review))
        #expect(router.nowActions.sheet?.isSending == true)

        gate.open()
        await sending.value
        #expect(router.nowActions.sheet == nil)
        #expect(router.nowActions.notice == .replySent)
    }

    @Test("a reply turns the shortcuts of every review and file off")
    func replyTurnsTheKeysOff() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        let file = ReviewFileTarget(taskID: 4818, index: 0, filesVersion: "v1", files: [])
        #expect(router.reviewQueueKeys(for: 4818, on: .review).isShellSheetOpen == false)

        _ = try await Self.openedReply(on: router)

        #expect(router.reviewQueueKeys(for: 4818, on: .review).isShellSheetOpen)
        #expect(router.reviewFileKeys(for: file, on: .review).isShellSheetOpen)
    }

    // MARK: Helpers

    /// Opens the reply sheet on the released card, as its Reply button does.
    private static func openedReply(
        on router: AppRouter,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> ReplyModel {
        await router.now.load()
        let card = try #require(router.now.cards.first { $0.id == "released-9001" }, sourceLocation: sourceLocation)
        #expect(router.nowActions.perform(.reply, on: card) == nil, sourceLocation: sourceLocation)
        guard case .reply(let reply) = router.nowActions.sheet else {
            Issue.record("no reply sheet", sourceLocation: sourceLocation)
            throw MissingReply()
        }

        return reply
    }

    private struct MissingReply: Error {}
}
