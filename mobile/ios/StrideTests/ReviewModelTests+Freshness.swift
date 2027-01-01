import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// Approve never acts on a review that was not read since the last
/// connection: each state between losing the connection, getting it back and
/// the fresh review.
extension ReviewModelTests {
    static func review(summary: String) throws -> Data {
        try DecisionFixtures.reviewData { $0["summary"] = summary }
    }

    // MARK: Coming back

    @Test("Approve is off between reconnecting and the fresh answer")
    func approveOffUntilFresh() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        await following.lose()
        following.expectNoDecision("offline")
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: FollowedReview.fetched))

        let gate = server.holdNextAsk()
        defer { gate.open() }
        await following.comeBack()
        following.expectNoDecision("the moment the connection is back")
        await gate.untilHeld()

        #expect(model.state == .review, "the saved review went while the fresh one was on its way")
        following.expectNoDecision("the fresh review is on its way")
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: FollowedReview.fetched), "nothing says the copy is old")

        gate.open()
        await waitUntil { model.canApprove }
        following.expectDecisions("the fresh review shows")
        #expect(server.asks == 2, "coming back did not ask exactly once")
    }

    @Test("the newer submission replaces the old before Approve is on")
    func newerSubmissionFirst() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        let before = try #require(model.content?.reviewRequestedAt)

        await following.lose()
        server.answer(try DecisionFixtures.reviewData { $0["review_requested_at"] = "2026-11-18T10:45:00Z" })
        let gate = server.holdNextAsk()
        defer { gate.open() }
        await following.comeBack()
        await gate.untilHeld()
        #expect(model.content?.reviewRequestedAt == before)
        following.expectNoDecision("the old submission still shows")

        gate.open()
        await waitUntil { model.canApprove }

        // Read in the step that first finds Approve on.
        #expect(model.content?.reviewRequestedAt == before.addingTimeInterval(75 * 60))
    }

    @Test("notes typed for the old one are kept")
    func notesKept() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        model.openRequestChanges()
        let sheet = try #require(model.changesSheet)
        sheet.text = "Please cover the empty list."
        try #require(sheet.canSend)

        await following.lose()
        server.answer(try DecisionFixtures.reviewData { $0["review_requested_at"] = "2026-11-18T10:45:00Z" })
        let gate = server.holdNextAsk()
        defer { gate.open() }
        await following.comeBack()
        await gate.untilHeld()
        #expect(sheet.canSend == false, "the notes can go out over a review that was not read again")

        gate.open()
        await waitUntil { model.canApprove }

        #expect(model.changesSheet === sheet, "the sheet closed or a new one took its place")
        #expect(sheet.text == "Please cover the empty list.")
        #expect(sheet.canSend)
    }

    @Test("an answer asked for before the connection was lost does not turn Approve on")
    func olderAnswer() async throws {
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

        await following.lose()
        await following.comeBack()
        await fresh.untilHeld()
        server.answer(try Self.review(summary: "Asked for before."))
        older.open()
        await refresh.value

        #expect(model.content?.summary == "Asked for before.")
        following.expectNoDecision("only an answer from before the loss has landed")
        #expect(model.offlineBanner != nil)

        server.answer(try Self.review(summary: "Read again."))
        fresh.open()
        await waitUntil { model.canApprove }
        #expect(model.content?.summary == "Read again.")
    }

    @Test("a connection lost and regained during the reload waits for the second reload")
    func lostAgain() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        let first = server.holdNextAsk()
        let second = server.holdNextAsk()
        defer {
            first.open()
            second.open()
        }

        await following.lose()
        await following.comeBack()
        await first.untilHeld()
        await following.lose()
        await following.comeBack()
        await second.untilHeld()
        server.answer(try Self.review(summary: "The first reload."))
        first.open()
        await waitUntil { model.content?.summary == "The first reload." }
        following.expectNoDecision("the first reload set out before the second loss")

        second.open()
        await waitUntil { model.canApprove }
        following.expectDecisions("the second reload answered")
        #expect(server.asks == 3)
    }

    /// The stream keeps only the newest state, so a follower can be handed
    /// online twice in a row.
    @Test("a loss too short for the follower to hear of still reads the review again")
    func missedLoss() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        await following.lose()
        await settle()

        // In one step: the follower wakes with the first online, and of the
        // rest finds only the last online waiting. The two reloads set out
        // together, so either can land first.
        following.connection.set(online: true)
        following.connection.set(online: false)
        following.connection.set(online: true)
        await waitUntil { model.canApprove }
        await settle()

        #expect(server.asks == 3, "the reload from before the loss nobody heard of was the last")
    }

    @Test("a reload that fails keeps Approve off until one answers")
    func failedReload() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        await following.lose()
        server.goOffline()
        await following.comeBack()
        await waitUntil { model.lastLoadFailed }
        following.expectNoDecision("the reload failed")
        #expect(model.offlineBanner != nil)
        #expect(model.state == .review)

        server.comeBack()
        await model.load()
        following.expectDecisions("a refresh read the review")
    }

    @Test("a refresh that answers before the reload turns Approve on, and the late answer changes nothing")
    func refreshOvertakes() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        let reload = server.holdNextAsk()
        let refresh = server.holdNextAsk()
        defer {
            following.stop()
            reload.open()
            refresh.open()
        }

        await following.lose()
        await following.comeBack()
        await reload.untilHeld()
        // A first refresh overtaken as the reload is, whose end the test can
        // wait for.
        let overtaken = Task { await model.load() }
        await refresh.untilHeld()
        server.answer(try Self.review(summary: "The last refresh."))
        await model.load()
        following.expectDecisions("a refresh asked for since the connection returned")

        server.answer(try Self.review(summary: "An overtaken answer."))
        reload.open()
        refresh.open()
        await overtaken.value
        await settle()
        #expect(model.content?.summary == "The last refresh.")
        following.expectDecisions("the overtaken answers landed")
    }

    // MARK: A reload that failed

    @Test("a reload that failed online is asked for again, and typed notes can go")
    func failedReloadAsksAgain() async throws {
        let pause = RequestGate()
        let following = try await FollowedReview(pauseBeforeRetry: { await pause.wait() })
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        model.openRequestChanges()
        let sheet = try #require(model.changesSheet)
        sheet.text = "Please cover the empty list."

        model.wentToTheBack()
        server.goOffline()
        model.cameToTheFront()
        await pause.untilHeld()
        #expect(sheet.canSend == false)
        #expect(server.asks == 2)

        // It fails once more, and is asked for again after that.
        pause.open()
        await pause.untilHeld()
        #expect(server.asks == 3)
        following.expectNoDecision("the second ask failed too")

        server.comeBack()
        pause.open()
        await waitUntil { sheet.canSend }
        #expect(server.asks == 4)
        #expect(sheet.text == "Please cover the empty list.")
        following.expectDecisions("the third ask read the review")
    }

    /// A pull to refresh leaves Request changes on, so the sheet can open
    /// over it, and then covers the next pull.
    @Test("a refresh that fails under an open sheet is asked for again, and typed notes can go")
    func failedRefreshUnderTheSheet() async throws {
        let pause = RequestGate()
        let following = try await FollowedReview(pauseBeforeRetry: { await pause.wait() })
        let (server, model) = (following.server, following.model)
        let held = server.holdNextAsk()
        defer {
            following.stop()
            held.open()
        }

        let refresh = Task { await model.load() }
        await held.untilHeld()
        model.openRequestChanges()
        let sheet = try #require(model.changesSheet)
        sheet.text = "Please cover the empty list."
        server.goOffline()
        held.open()
        await refresh.value
        #expect(sheet.canSend == false)

        server.comeBack()
        await pause.untilHeld()
        pause.open()
        await waitUntil { sheet.canSend }
        #expect(server.asks == 3)
        #expect(sheet.text == "Please cover the empty list.")
    }

    enum Meanwhile: CaseIterable {
        case offline, inTheBack, covered, askedAnew
    }

    @Test("a failed reload is left alone once its moment passed", arguments: Meanwhile.allCases)
    func failedReloadLeftAlone(meanwhile: Meanwhile) async throws {
        let pause = RequestGate()
        let following = try await FollowedReview(pauseBeforeRetry: { await pause.wait() })
        let (server, model) = (following.server, following.model)
        let newer = RequestGate()
        defer {
            following.stop()
            newer.open()
        }
        await following.lose()
        server.goOffline()
        await following.comeBack()
        await pause.untilHeld()
        try #require(server.asks == 2)
        var asks = 2

        switch meanwhile {
        case .offline:
            await following.lose()
        case .inTheBack:
            model.wentToTheBack()
        case .covered:
            await following.stopFollowing()
        case .askedAnew:
            let held = server.holdNextAsk()
            Task { await model.load() }
            await held.untilHeld()
            Task {
                await newer.wait()
                held.open()
            }
            asks = 3
        }
        pause.open()
        await settle()

        #expect(server.asks == asks)
    }

    /// The person can pull again, and nothing was lost since the last answer.
    @Test("a failed refresh of a review read since the last connection is not asked for again")
    func failedRefreshLeftAlone() async throws {
        let pause = RequestGate()
        let following = try await FollowedReview(pauseBeforeRetry: { await pause.wait() })
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        server.goOffline()
        await model.load()
        await pause.untilHeld()
        pause.open()
        await settle()

        #expect(server.asks == 2)
        #expect(model.offlineBanner != nil)
    }

    // MARK: Decided elsewhere

    @Test("Already decided stays through a lost connection and the background, and asks nothing")
    func decidedElsewhere() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        server.answerNotFound()
        model.show(DecisionFixtures.conflict(.alreadyDecided, status: .approved, by: "Sam Rivera"))

        await following.lose()
        await following.comeBack()
        model.wentToTheBack()
        model.cameToTheFront()
        await settle()

        #expect(server.asks == 1)
        #expect(model.state == .review, "gone took the place of who decided")
        #expect(model.offlineBanner == nil)
        following.expectNoDecision("decided elsewhere")
    }

    @Test("a review that went while offline leaves every decision off")
    func goneWhileOffline() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }

        await following.lose()
        server.answerNotFound()
        await following.comeBack()
        await waitUntil { model.state == .unavailable }

        following.expectNoDecision("the review went")
        #expect(model.isOffline == false)
    }

    @Test("a screen and its open sheet that both follow ask once")
    func twoFollowers() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        let sheet = Task { await model.observe() }
        defer { sheet.cancel() }
        await waitUntil { following.connection.listeners == 2 }
        await settle()
        #expect(server.asks == 1, "a second follower read a fresh review again")

        await following.lose()
        await settle()
        await following.comeBack()
        await waitUntil { model.canApprove }
        await settle()
        #expect(server.asks == 2)
    }

    @Test("coming back with nothing saved shows no review to decide until it answers")
    func nothingSaved() async throws {
        let server = ReviewServer()
        let connection = ConnectivitySwitch(online: false)
        let model = server.model(following: connection, now: { FollowedReview.fetched })
        server.goOffline()
        await model.load()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { model.isOnline == false }
        #expect(model.state == .nothingSaved)

        server.comeBack()
        let gate = server.holdNextAsk()
        defer { gate.open() }
        connection.set(online: true)
        await gate.untilHeld()
        #expect(model.state == .nothingSaved)
        #expect(model.canApprove == false)
        #expect(model.offlineBanner == nil)

        gate.open()
        await waitUntil { model.canApprove }
        #expect(model.state == .review)
    }

    @Test("a first load still on its way when the connection returns shows as loading")
    func loadingThroughTheReturn() async {
        let server = ReviewServer()
        let connection = ConnectivitySwitch(online: false)
        let model = server.model(following: connection, now: { FollowedReview.fetched })
        let first = server.holdNextAsk()
        let second = server.holdNextAsk()
        defer {
            first.open()
            second.open()
        }
        let loading = Task { await model.load() }
        await first.untilHeld()
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { model.isOnline == false }

        connection.set(online: true)
        await second.untilHeld()
        #expect(model.state == .loading, "nothing saved shows while the review is on its way")

        first.open()
        second.open()
        await loading.value
        await waitUntil { model.canApprove }
    }

    // MARK: Decided meanwhile

    @Test("an approval on its way through a lost connection ends decided, with nothing left to read")
    func approvedMeanwhile() async throws {
        let challenge = RequestGate()
        let reload = RequestGate()
        let heard = HeardRequests()
        let connection = ConnectivitySwitch(online: true)
        let api = heard.fixtures(hold: { id in
            if id == Operations.CreateMyReviewApprovalChallenge.id { await challenge.wait() }
            if id == Operations.GetMyReview.id, heard.operations.count > 1 { await reload.wait() }
        }).client
        let model = ReviewModel(
            taskID: 4812,
            api: api,
            connectivity: connection.connectivity,
            approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match)
        )
        await model.load()
        let observing = Task { await model.observe() }
        defer {
            observing.cancel()
            challenge.open()
            reload.open()
        }
        await waitUntil { connection.isListening }

        let approving = Task { await model.approve(web: StubWebAuthenticator(outcome: .allow)) }
        await challenge.untilHeld()
        connection.set(online: false)
        await waitUntil { model.isOnline == false }
        connection.set(online: true)
        await reload.untilHeld()
        challenge.open()
        await approving.value

        #expect(model.approved != nil)
        #expect(model.offlineBanner == nil, "an approved review still shows as an offline copy")
        #expect(model.canApprove == false)
        #expect(model.canRequestChanges == false)
    }

    @Test("a refresh that fails while an approval is on its way leaves no offline copy behind")
    func refreshFailsDuringApproval() async throws {
        let challenge = RequestGate()
        let heard = HeardRequests()
        let api = heard.fixtures(
            status: { id in id == Operations.GetMyReview.id && heard.operations.count > 1 ? 503 : nil },
            hold: { id in if id == Operations.CreateMyReviewApprovalChallenge.id { await challenge.wait() } }
        ).client
        let model = ReviewModel(
            taskID: 4812,
            api: api,
            connectivity: ConnectivitySwitch(online: true).connectivity,
            approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match)
        )
        defer { challenge.open() }
        await model.load()

        let approving = Task { await model.approve(web: StubWebAuthenticator(outcome: .allow)) }
        await challenge.untilHeld()
        await model.load()
        #expect(model.offlineBanner != nil)
        challenge.open()
        await approving.value

        #expect(model.approved != nil)
        #expect(model.offlineBanner == nil, "an approved review still shows as an offline copy")
    }

    @Test("a review decided here asks nothing when the connection returns")
    func decidedThenBack() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        await model.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.approved != nil)

        await following.lose()
        await following.comeBack()
        await settle()

        #expect(server.asks == 1)
        #expect(model.offlineBanner == nil)
        #expect(model.canApprove == false)
    }

    // MARK: Resubmitted

    @Test("Reload after a resubmission keeps Approve off until the new version shows")
    func reloadAfterResubmission() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        defer { following.stop() }
        model.show(DecisionFixtures.conflict(.resubmitted, status: nil, by: nil))
        server.answer(try Self.review(summary: "The new version."))
        let gate = server.holdNextAsk()
        defer { gate.open() }

        let reload = Task { await model.reload() }
        await gate.untilHeld()
        #expect(model.conflict == nil)
        following.expectNoDecision("the old version still shows")
        #expect(model.offlineBanner == nil, "a resubmission is not a lost connection")

        gate.open()
        await reload.value
        #expect(model.content?.summary == "The new version.")
        following.expectDecisions("the new version shows")
    }

    // MARK: Nobody following

    @Test("back from a screen that covered the review, Approve waits until it is read again")
    func backFromACover() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        await following.stopFollowing()
        following.expectNoDecision("nobody would hear of a lost connection")
        #expect(model.offlineBanner == nil)

        // The screen starts both again, as its tasks do.
        let gate = server.holdNextAsk()
        defer { gate.open() }
        let loading = Task { await model.load() }
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await gate.untilHeld()
        await settle()
        following.expectNoDecision("the review is on its way")

        gate.open()
        await loading.value
        following.expectDecisions("the review was read again")
        #expect(server.asks == 2, "the follower asked beside the screen")
    }

    @Test("a follower that returns on its own reads the review again")
    func followerReturnsAlone() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        await following.stopFollowing()

        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { model.canApprove }

        following.expectDecisions("the review was read again")
        #expect(server.asks == 2)
    }

    @Test("a sheet that still follows keeps the review decidable when its screen goes")
    func sheetKeepsFollowing() async throws {
        let following = try await FollowedReview()
        let sheet = Task { await following.model.observe() }
        defer { sheet.cancel() }
        await waitUntil { following.connection.listeners == 2 }

        await following.stopFollowing()

        following.expectDecisions("the sheet still follows the connection")
        #expect(following.server.asks == 1)
    }

    @Test("a reload its screen asked for reaches the sheet that stays when the screen goes")
    func reloadOutlivesTheScreen() async throws {
        let following = try await FollowedReview()
        let (server, model) = (following.server, following.model)
        let sheet = Task { await model.observe() }
        defer { sheet.cancel() }
        await waitUntil { following.connection.listeners == 2 }
        await settle()
        let gate = server.holdNextAsk()
        defer { gate.open() }
        await following.lose()
        await settle()
        await following.comeBack()
        await gate.untilHeld()

        // A request given up on would fail here, as one the system cancels does.
        server.goOffline()
        await following.stopFollowing()
        await settle()
        server.comeBack()
        gate.open()

        await waitUntil { model.canRequestChanges }
        #expect(server.asks == 2)
    }
}
