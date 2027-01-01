import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// Approve waits for the review to be read again after the app was in the
/// background, where iOS stops it and tells it of no connection lost and
/// regained, and after an answer that landed while nobody would have heard.
extension ReviewModelTests {
    @Test("back from the background, Approve waits until the review is read again")
    func backFromTheBackground() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        model.wentToTheBack()
        following.expectNoDecision("nobody would hear of a lost connection")
        #expect(model.offlineBanner == nil)
        #expect(server.asks == 1, "the app in the back asked the server")

        server.answer(try Self.review(summary: "Read again."))
        let gate = server.holdNextAsk()
        defer { gate.open() }
        model.cameToTheFront()
        await gate.untilHeld()
        following.expectNoDecision("the review is on its way")

        gate.open()
        await waitUntil { model.canApprove }
        #expect(model.content?.summary == "Read again.")
        following.expectDecisions("the review was read again")
        #expect(server.asks == 2)
    }

    @Test("an answer asked for before the background does not turn Approve on")
    func answerFromBeforeTheBackground() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        let older = server.holdNextAsk()
        let fresh = server.holdNextAsk()
        defer {
            older.open()
            fresh.open()
        }
        let refresh = Task { await model.load() }
        await older.untilHeld()

        model.wentToTheBack()
        model.cameToTheFront()
        await fresh.untilHeld()
        older.open()
        await refresh.value
        following.expectNoDecision("only an answer from before the background has landed")

        fresh.open()
        await waitUntil { model.canApprove }
    }

    /// As after the person leaves for iOS Settings to turn Airplane Mode off:
    /// the app still runs for some seconds, then stops.
    @Test("a connection that returns in the background waits for the front to read the review")
    func connectionReturnsInTheBack() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        await following.lose()
        model.wentToTheBack()
        await following.comeBack()
        await settle()
        #expect(server.asks == 1, "a review read in the back can be old by the return")
        following.expectNoDecision("the app is in the back")

        let gate = server.holdNextAsk()
        defer { gate.open() }
        model.cameToTheFront()
        await gate.untilHeld()
        following.expectNoDecision("the review is on its way")

        gate.open()
        await waitUntil { model.canApprove }
        following.expectDecisions("the front read the review")
        #expect(server.asks == 2)
    }

    @Test("an answer that lands in the background turns nothing on, then or at the front")
    func answerInTheBack() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        model.wentToTheBack()
        server.answer(try Self.review(summary: "Read in the back."))
        await model.load()
        #expect(model.content?.summary == "Read in the back.")
        following.expectNoDecision("the app is in the back")

        let gate = server.holdNextAsk()
        defer { gate.open() }
        model.cameToTheFront()
        await gate.untilHeld()
        following.expectNoDecision("the review shown was read in the back")

        gate.open()
        await waitUntil { model.canApprove }
        #expect(server.asks == 3)
    }

    @Test("an answer asked for in the background that lands at the front turns nothing on")
    func askedForInTheBack() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        let inTheBack = server.holdNextAsk()
        let fresh = server.holdNextAsk()
        defer {
            inTheBack.open()
            fresh.open()
        }

        model.wentToTheBack()
        let refresh = Task { await model.load() }
        await inTheBack.untilHeld()
        model.cameToTheFront()
        await fresh.untilHeld()
        inTheBack.open()
        await refresh.value
        following.expectNoDecision("the connection can have gone since the ask")

        fresh.open()
        await waitUntil { model.canApprove }
    }

    @Test("coming to the front without having gone to the back asks nothing")
    func neverInTheBack() async throws {
        let following = try await FollowedReview()
        defer { following.stop() }

        following.model.cameToTheFront()
        await settle()

        following.expectDecisions("the app never left the screen")
        #expect(following.server.asks == 1)
    }

    @Test("a review back at the front offline is read once the connection returns")
    func frontWhileOffline() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        model.wentToTheBack()
        await following.lose()
        model.cameToTheFront()
        await settle()
        #expect(server.asks == 1, "an ask set out with no connection")
        following.expectNoDecision("offline")

        await following.comeBack()
        await waitUntil { model.canApprove }
        #expect(server.asks == 2)
    }

    @Test("a review under another screen is read again only when its screen shows")
    func coveredInTheBackground() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        await following.stopFollowing()

        model.wentToTheBack()
        model.cameToTheFront()
        await settle()
        #expect(server.asks == 1)
        following.expectNoDecision("nobody follows the connection")

        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { model.canApprove }
        #expect(server.asks == 2)
    }

    @Test("a review decided here asks nothing after the background")
    func decidedInTheBackground() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        await model.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.approved != nil)

        model.wentToTheBack()
        model.cameToTheFront()
        await settle()

        #expect(server.asks == 1)
        #expect(model.approved != nil)
    }

    enum Decision: CaseIterable {
        case approval, changes
        /// Approved here after someone else decided it: a 409.
        case elsewhere
    }

    /// The server takes a decision, this person's or someone else's, while
    /// the answer to this person's is on its way and they leave and return,
    /// so the review read at the front went.
    @Test("a decision's outcome shows over a review the front found gone", arguments: Decision.allCases)
    func decisionOvertaken(decision: Decision) async throws {
        let decisionID = decision == .changes ? Operations.RequestMyReviewChanges.id : Operations.ApproveMyReview.id
        let refusal = try JSONSerialization.data(withJSONObject: [
            "error": "already_decided",
            "message": "This review has already been decided.",
            "review": [
                "task_id": 4812,
                "identifier": "W101",
                "review_status": "approved",
                "review_requested_at": "2026-11-18T09:30:00Z",
                "reviewed_at": "2026-11-18T09:40:00Z",
                "reviewed_by": "Sam Rivera",
            ] as [String: Any],
        ] as [String: Any])
        let isRefused = decision == .elsewhere
        let answer = RequestGate()
        let heard = HeardRequests()
        let isReadAgain: @Sendable (String) -> Bool = { id in
            id == Operations.GetMyReview.id && heard.bodies(of: id).count > 1
        }
        let connection = ConnectivitySwitch(online: true)
        let api = heard.fixtures(
            replacing: isRefused ? [decisionID: refusal] : [:],
            statuses: isRefused ? [decisionID: 409] : [:],
            answering: { id in isReadAgain(id) ? Data(#"{"error": "Not Found"}"#.utf8) : nil },
            status: { id in isReadAgain(id) ? 404 : nil },
            hold: { id in if id == decisionID { await answer.wait() } }
        ).client
        let model = ReviewModel(
            taskID: 4812,
            api: api,
            connectivity: connection.connectivity,
            approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match)
        )
        await model.load()
        let following = Task { await model.observe() }
        defer {
            following.cancel()
            answer.open()
        }
        await waitUntil { connection.isListening }
        let deciding = Task {
            switch decision {
            case .approval, .elsewhere: await model.approve(web: StubWebAuthenticator(outcome: .allow))
            case .changes: _ = await model.requestChanges(notes: "Please cover the empty list.")
            }
        }
        await answer.untilHeld()

        model.wentToTheBack()
        model.cameToTheFront()
        await waitUntil { model.state == .unavailable }
        answer.open()
        await deciding.value

        #expect(model.isDecided == !isRefused)
        #expect((model.conflict != nil) == isRefused)
        #expect(model.state == .review, "gone took the place of the decision")
        #expect(model.canOpenOnWeb == false)
        #expect(model.canApprove == false)
        #expect(model.canRequestChanges == false)
    }

    @Test("typed notes wait in their sheet after the background too")
    func notesAfterTheBackground() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        model.openRequestChanges()
        let sheet = try #require(model.changesSheet)
        sheet.text = "Please cover the empty list."
        try #require(sheet.canSend)

        model.wentToTheBack()
        let gate = server.holdNextAsk()
        defer { gate.open() }
        model.cameToTheFront()
        await gate.untilHeld()
        #expect(sheet.canSend == false)
        #expect(sheet.isOffline == false, "the sheet says it needs a connection, which it has")

        gate.open()
        await waitUntil { sheet.canSend }
        #expect(sheet.text == "Please cover the empty list.")
    }

    // MARK: Nobody following

    /// The server finds the change too large after the person opened a file
    /// over the review, so the reload answers with nobody following.
    @Test("a reload that answers while another screen covers the review turns nothing on")
    func reloadUnderACover() async throws {
        let challengeID = Operations.CreateMyReviewApprovalChallenge.id
        let challenge = RequestGate()
        let reload = RequestGate()
        let heard = HeardRequests()
        let connection = ConnectivitySwitch(online: true)
        let body = try JSONSerialization.data(withJSONObject: [
            "error": "too_large_for_phone",
            "message": "Approve it on a tablet or on the web.",
            "size": ["files": 14, "files_unknown": false, "changed_lines": 652, "truncated": false] as [String: Any],
            "limits": ["max_files": 10, "max_changed_lines": 500],
        ])
        let api = heard.fixtures(
            replacing: [challengeID: body],
            statuses: [challengeID: 422],
            hold: { id in
                if id == challengeID { await challenge.wait() }
                if id == Operations.GetMyReview.id, heard.bodies(of: id).count == 3 { await reload.wait() }
            }
        ).client
        let model = ReviewModel(
            taskID: 4812,
            api: api,
            connectivity: connection.connectivity,
            approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match)
        )
        await model.load()
        let covered = Task { await model.observe() }
        await waitUntil { connection.isListening }
        let approving = Task { await model.approve(web: StubWebAuthenticator(outcome: .allow)) }
        await challenge.untilHeld()

        covered.cancel()
        await covered.value
        challenge.open()
        await approving.value
        try #require(heard.bodies(of: Operations.GetMyReview.id).count == 2)
        #expect(model.canRequestChanges == false, "nobody would have heard of a connection lost since")

        let back = Task { await model.observe() }
        defer {
            back.cancel()
            reload.open()
        }
        await reload.untilHeld()
        #expect(model.canRequestChanges == false)
        reload.open()
        await waitUntil { model.canRequestChanges }
    }

    // MARK: The router

    @Test("the app's way to the back and front reaches every review open on a tab")
    func routerReachesOpenReviews() async throws {
        let (router, model, observing) = try await Self.reviewOnARouter()
        defer { observing.cancel() }

        router.sceneChanged(to: .background)
        #expect(model.canRequestChanges == false)

        await router.cameToFront()
        await waitUntil { model.canRequestChanges }
    }

    /// Face ID's prompt and Control Center leave the scene inactive.
    @Test("a scene still on screen leaves every decision on", arguments: [ScenePhase.inactive, .active])
    func sceneOnScreen(phase: ScenePhase) async throws {
        let (router, model, observing) = try await Self.reviewOnARouter()
        defer { observing.cancel() }

        router.sceneChanged(to: phase)

        #expect(model.canRequestChanges)
    }

    /// As when the server answers a tapped notification's route after the
    /// person went Home: the review opens while iOS still runs the app.
    @Test("a review opened while the app is in the back is read again at the front")
    func openedInTheBack() async throws {
        let connection = ConnectivitySwitch(online: true)
        let router = AppRouter(api: FixtureAPI().client, connectivity: connection.connectivity)
        router.follow(.shell)
        router.sceneChanged(to: .background)
        router.push(.review(4812), on: .review)
        let model = router.reviewModel(for: 4812, on: .review)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }
        await model.load()
        #expect(model.state == .review)
        #expect(model.canRequestChanges == false, "the connection can have gone since")

        await router.cameToFront()
        await waitUntil { model.canRequestChanges }

        // And one opened after the return needs no second look.
        router.push(.review(4813), on: .review)
        let next = router.reviewModel(for: 4813, on: .review)
        await next.load()
        #expect(next.canRequestChanges)
    }

    @Test("a review whose sheet outlived its screen is read again too")
    func routerReachesTheSheetsReview() async throws {
        let changesID = Operations.RequestMyReviewChanges.id
        let changes = RequestGate()
        let heard = HeardRequests()
        let connection = ConnectivitySwitch(online: true)
        let fixtures = heard.fixtures(
            replacing: [changesID: try JSONSerialization.data(withJSONObject: ["error": "refused"])],
            statuses: [changesID: 500],
            hold: { id in if id == changesID { await changes.wait() } }
        )
        let router = AppRouter(api: fixtures.client, connectivity: connection.connectivity)
        router.follow(.shell)
        router.push(.review(4812), on: .review)
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        model.openRequestChanges()
        let sheet = try #require(router.changesSheet)
        sheet.text = "Fix it."
        let following = Task { await sheet.followConnection() }
        defer {
            following.cancel()
            changes.open()
        }
        await waitUntil { connection.isListening }
        let sending = Task { await sheet.send() }
        await changes.untilHeld()
        router.paths[.review] = []
        try #require(router.screenModels.keptReview(4812, on: .review) == nil)
        changes.open()
        await sending.value
        try #require(sheet.canSend, "the refused send left no sheet to send again from")

        router.sceneChanged(to: .background)
        #expect(sheet.canSend == false)

        await router.cameToFront()
        await waitUntil { sheet.canSend }
        #expect(heard.bodies(of: Operations.GetMyReview.id).count == 2)
    }

    /// Review 4812 open on the Review tab, followed as its screen does.
    private static func reviewOnARouter(
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (AppRouter, ReviewModel, Task<Void, Never>) {
        let connection = ConnectivitySwitch(online: true)
        let router = AppRouter(api: FixtureAPI().client, connectivity: connection.connectivity)
        router.follow(.shell)
        router.push(.review(4812), on: .review)
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        let observing = Task { await model.observe() }
        await waitUntil(sourceLocation: sourceLocation) { connection.isListening }
        try #require(model.canRequestChanges, sourceLocation: sourceLocation)
        return (router, model, observing)
    }
}
