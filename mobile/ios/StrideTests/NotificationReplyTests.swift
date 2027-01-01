import Foundation
import os
import Testing
import UIKit

@testable import Stride
@testable import StrideKit

/// A reply to a review notification (W3455): what is sent, whether the note is
/// kept, and which notice shows, for each way it can end. What a notice says and
/// opens is in `ReplyNoticeTests`.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationReplyTests {
    private nonisolated static let changesID = ReplyBench.changesID

    // MARK: Sent

    @Test("a reply sends the note with the pushed time")
    func sendsWithThePushedTime() async throws {
        let bench = ReplyBench()
        let reply = try #require(ReviewReply(
            action: NotificationCategories.replyAction,
            text: "  Move the query into Organizations.\n",
            userInfo: [
                "kind": "review_requested", "task_id": "4812", "board_id": "55",
                "review_requested_at": "2026-11-18T09:30:00Z", PushedReview.signInKey: ReplyBench.signIn,
            ],
            title: "W101 is ready for review",
            body: ""
        ))

        await bench.sender.send(reply)

        let bodies = try bench.bodies()
        try #require(bodies.count == 1)
        #expect(bodies[0]["review_requested_at"] as? String == "2026-11-18T09:30:00Z")
        let sentTheNote = bodies[0]["notes"] as? String == "Move the query into Organizations."
        #expect(sentTheNote)
        // Nothing else is asked, least of all the submission as it is now.
        #expect(bench.heard.operations == [Self.changesID])
        #expect(bench.kept() == nil)
    }

    @Test("a reply that landed says nothing, drops the cached review and takes an older notice away")
    func landedSaysNothing() async {
        let heard = HeardRequests()
        let bench = ReplyBench(heard.fixtures(isOffline: { heard.keys(of: Self.changesID).count <= 2 }), heard: heard)
        await bench.sender.send(ReplyBench.reply("First"))
        #expect(bench.notices.shown == [ReplyNotice.id(taskID: 4812)])
        #expect(bench.forgotten.isEmpty)

        await bench.sender.send(ReplyBench.reply("Second"))

        #expect(bench.notices.posted.count == 1)
        #expect(bench.notices.shown.isEmpty)
        #expect(bench.forgotten == [4812])
        #expect(bench.kept() == nil)
    }

    // MARK: Over

    @Test("a conflict shows the resubmitted notice")
    func resubmitted() async {
        let bench = ReplyBench(status: 409, body: ReplyBench.conflict("resubmitted"))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(.conflict(.resubmitted), for: ReplyBench.reply())])
        #expect(bench.keys.count == 1)
        #expect(bench.kept() == nil)
        // The review still waits on the person, as a new submission.
        #expect(bench.forgotten.isEmpty)
    }

    @Test("a review decided elsewhere says who decided it, once, and keeps nothing", arguments: [
        ("approved", ReviewDecision.approved), ("changes_requested", .changesRequested),
    ])
    func decided(status: String, decision: ReviewDecision) async throws {
        let bench = ReplyBench(status: 409, body: ReplyBench.conflict("already_decided", status: status, by: "Ana Lima"))
        let at = try Date("2026-11-18T09:40:00Z", strategy: .iso8601)

        await bench.sender.send(ReplyBench.reply())

        let conflict = ReviewConflictState.alreadyDecided(by: "Ana Lima", decision: decision, at: at)
        #expect(bench.notices.posted == [ReplyNotice(.conflict(conflict), for: ReplyBench.reply())])
        #expect(bench.keys.count == 1)
        #expect(bench.kept() == nil)
        #expect(bench.forgotten == [4812])
    }

    @Test("a review nobody decided never says that someone did", arguments: [nil, "pending"] as [String?])
    func noLongerWaiting(status: String?) async {
        let bench = ReplyBench(status: 409, body: ReplyBench.conflict("already_decided", status: status))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(.conflict(.noLongerWaiting), for: ReplyBench.reply())])
        #expect(bench.keys.count == 1)
        #expect(bench.kept() == nil)
        #expect(bench.forgotten == [4812])
    }

    @Test("a deleted review shows the notice, once, and keeps nothing")
    func gone() async {
        let bench = ReplyBench(status: 404, body: ReplyBench.json(#"{"error": "Not Found"}"#))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(.gone, for: ReplyBench.reply())])
        #expect(bench.keys.count == 1)
        #expect(bench.kept() == nil)
        #expect(bench.forgotten == [4812])
    }

    // MARK: Refused

    /// An answer that takes nothing, and what it means for the person.
    struct Refusal: Sendable, CustomTestStringConvertible {
        let status: Int
        let body: String
        let outcome: ReplyOutcome

        var testDescription: String { "\(status) \(outcome)" }
    }

    private nonisolated static let refusals = [
        Refusal(
            status: 403,
            body: #"{"error": "plan_required", "feature": "mobile_app", "message": "Upgrade to use the app."}"#,
            outcome: .problem(.planRequired)
        ),
        Refusal(status: 403, body: #"{"error": "Forbidden"}"#, outcome: .problem(.notAllowed)),
        Refusal(status: 422, body: #"{"errors": {"notes": ["can't be blank"]}}"#, outcome: .problem(.refused)),
        Refusal(status: 400, body: #"{"error": "bad request"}"#, outcome: .problem(.failed)),
        Refusal(status: 401, body: #"{"error": "unauthorized"}"#, outcome: .problem(.failed)),
        Refusal(status: 409, body: "<html>Conflict</html>", outcome: .problem(.failed)),
        Refusal(status: 426, body: #"{"error": "upgrade_required"}"#, outcome: .problem(.failed)),
        Refusal(status: 500, body: #"{"error": "refused"}"#, outcome: .problem(.failed)),
        Refusal(status: 503, body: "", outcome: .problem(.failed)),
    ]

    @Test("a refused reply is sent once, keeps the note and says why", arguments: refusals)
    func refused(refusal: Refusal) async {
        let bench = ReplyBench(status: refusal.status, body: ReplyBench.json(refusal.body))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(refusal.outcome, for: ReplyBench.reply())])
        #expect(bench.keys.count == 1)
        #expect(bench.keeps("Fix it."))
        #expect(bench.forgotten.isEmpty)
    }

    @Test("a build with no client keeps the note and says it could not be sent")
    func noClient() async {
        let bench = ReplyBench()
        let sender = NotificationReply(
            flow: nil, keptNotes: bench.keptNotes, notices: bench.notices.notices, signInID: bench.signIn.read, background: bench.background.time
        )

        await sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(.failed, for: ReplyBench.reply())])
        #expect(bench.keeps("Fix it."))
    }

    // MARK: No connection

    @Test("a lost connection keeps the note")
    func lostConnection() async throws {
        let bench = ReplyBench.offline()

        await bench.sender.send(ReplyBench.reply("  Fix it.  "))

        #expect(bench.notices.posted == [ReplyNotice(.offline, for: ReplyBench.reply())])
        #expect(bench.keeps("Fix it."))
        #expect(bench.forgotten.isEmpty)
        // Kept with the key it went out with, so sending it again is the same
        // decision should an answer have been lost.
        try #require(bench.keys.count == 2)
        let keptKey = try #require(bench.kept()).key
        #expect(bench.keys == [keptKey, keptKey])
    }

    @Test("the resend uses the same key")
    func resendsWithTheSameKey() async throws {
        let heard = HeardRequests()
        let bench = ReplyBench(heard.fixtures(isOffline: { heard.keys(of: Self.changesID).count == 1 }), heard: heard)

        await bench.sender.send(ReplyBench.reply())

        try #require(bench.keys.count == 2)
        #expect(bench.keys[0] != nil)
        #expect(bench.keys[0] == bench.keys[1])
        let bodies = heard.bodies(of: Self.changesID)
        let sameBody = bodies[0] != nil && bodies[0] == bodies[1]
        #expect(sameBody)
        #expect(bench.notices.posted.isEmpty)
        #expect(bench.kept() == nil)
    }

    @Test("one decision is reported")
    func oneDecision() async {
        let server = DecidingServer()
        let heard = HeardRequests()
        let bench = ReplyBench(
            heard.fixtures(
                replacing: [:],
                isOffline: { server.losesTheAnswer(to: heard.keys(of: Self.changesID).last ?? nil) },
                answering: { _ in
                    server.status(of: heard.keys(of: Self.changesID).last ?? nil) == nil
                        ? nil : ReplyBench.conflict("already_decided", status: "changes_requested", by: "Ana Lima")
                },
                status: { _ in server.status(of: heard.keys(of: Self.changesID).last ?? nil) }
            ),
            heard: heard
        )

        await bench.sender.send(ReplyBench.reply())

        // The first try decided it and its answer was lost: the second is told
        // the same, not that the review was already decided.
        #expect(bench.keys.count == 2)
        #expect(server.decisions.count == 1)
        #expect(bench.notices.posted.isEmpty)
        #expect(bench.kept() == nil)
    }

    // MARK: Blank and too long

    @Test(
        "a blank note is not sent",
        arguments: ["", "   ", "\n\t\n", "\u{200B}", "\u{0301}", "\u{00A0}\u{2028}", "\u{FEFF}\u{0007}"]
    )
    func blank(text: String) async {
        let bench = ReplyBench()

        await bench.sender.send(ReplyBench.reply(text))

        #expect(bench.heard.operations.isEmpty)
        #expect(bench.notices.posted == [ReplyNotice(.empty, for: ReplyBench.reply())])
        #expect(bench.kept() == nil)
        #expect(bench.background.begun == 0)
    }

    @Test("a blank reply leaves the note kept from an earlier one alone")
    func blankKeepsAnOlderNote() async {
        let bench = ReplyBench.offline()
        await bench.sender.send(ReplyBench.reply("Fix it."))

        await bench.sender.send(ReplyBench.reply("  "))

        #expect(bench.keeps("Fix it."))
        #expect(bench.notices.posted.last == ReplyNotice(.empty, for: ReplyBench.reply()))
    }

    @Test("a note over the limit is kept and not sent")
    func tooLong() async {
        let bench = ReplyBench()
        let text = String(repeating: "a", count: 10_001)

        await bench.sender.send(ReplyBench.reply(text))

        #expect(bench.heard.operations.isEmpty)
        #expect(bench.notices.posted == [ReplyNotice(.tooLong, for: ReplyBench.reply())])
        #expect(bench.keeps(text))
    }

    @Test("a note of exactly the limit is sent, counted without the space around it, an emoji as one", arguments: [
        String(repeating: "a", count: 10_000),
        "  " + String(repeating: "a", count: 10_000) + "\n\n",
        String(repeating: "a", count: 9_999) + "👍",
    ])
    func atTheLimit(text: String) async {
        let bench = ReplyBench()

        await bench.sender.send(ReplyBench.reply(text))

        #expect(bench.keys.count == 1)
        #expect(bench.notices.posted.isEmpty)
    }

    // MARK: Whose it is

    @Test("a reply for another account is not sent", arguments: ["sign-in-2", nil])
    func anotherAccount(now: String?) async {
        let bench = ReplyBench(signIn: SignInIDBox(now))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.heard.operations.isEmpty)
        #expect(bench.notices.posted == [ReplyNotice(.signInChanged, for: ReplyBench.reply())])
        #expect(bench.kept() == nil)
        // Neither is it kept for the person who typed it, should they come back.
        bench.signIn.become(ReplyBench.signIn)
        #expect(bench.kept() == nil)
    }

    @Test("a blank or too long reply for another account says only that the sign-in changed", arguments: [
        " ", String(repeating: "a", count: 10_001),
    ])
    func anotherAccountComesFirst(text: String) async {
        let bench = ReplyBench(signIn: SignInIDBox("sign-in-2"))

        await bench.sender.send(ReplyBench.reply(text))

        #expect(bench.notices.posted == [ReplyNotice(.signInChanged, for: ReplyBench.reply())])
        #expect(bench.kept() == nil)
    }

    @Test("the note is not shown to the other account")
    func noteStaysPrivate() async {
        let bench = ReplyBench.offline()
        await bench.sender.send(ReplyBench.reply())
        #expect(bench.kept() != nil)

        bench.signIn.become("sign-in-2")

        #expect(bench.keptNotes.take(4812) == nil)
        // Gone for good, not only hidden.
        bench.signIn.become(ReplyBench.signIn)
        #expect(bench.keptNotes.take(4812) == nil)
    }

    @Test("a sign-in that ends while the note is on its way says so, and keeps nothing of it", arguments: ["sign-in-2", nil])
    func signInEndsDuringTheSend(next: String?) async {
        let heard = HeardRequests()
        let signIn = SignInIDBox(ReplyBench.signIn)
        let bench = ReplyBench(
            heard.fixtures(
                replacing: [Self.changesID: ReplyBench.json(#"{"error": "unauthorized"}"#)],
                statuses: [Self.changesID: 401],
                hold: { _ in signIn.become(next) }
            ),
            heard: heard,
            signIn: signIn
        )

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(.signInChanged, for: ReplyBench.reply())])
        #expect(bench.kept() == nil)
    }

    @Test("a second try is not made under another sign-in")
    func noResendUnderAnotherSignIn() async {
        let heard = HeardRequests()
        let signIn = SignInIDBox(ReplyBench.signIn)
        let bench = ReplyBench(
            heard.fixtures(isOffline: {
                signIn.become("sign-in-2")
                return true
            }),
            heard: heard,
            signIn: signIn
        )

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.keys.count == 1)
        #expect(bench.notices.posted == [ReplyNotice(.signInChanged, for: ReplyBench.reply())])
    }

    // MARK: Before the first unlock

    @Test("unreadable tokens keep the note")
    func unreadableTokens() async {
        let bench = ReplyBench()
        bench.signIn.refuse(with: AuthStoreError.keychain(-25308))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.heard.operations.isEmpty)
        // Nobody can say whose it is yet, so nothing hands it out.
        #expect(bench.keptNotes.take(4812) == nil)
        bench.signIn.become(ReplyBench.signIn)
        #expect(bench.keeps("Fix it."))
    }

    @Test("a note kept before the first unlock is not shown to somebody else after it")
    func unreadableThenSomebodyElse() async {
        let bench = ReplyBench()
        bench.signIn.refuse(with: AuthStoreError.keychain(-25308))
        await bench.sender.send(ReplyBench.reply())

        bench.signIn.become("sign-in-2")

        #expect(bench.keptNotes.take(4812) == nil)
    }

    @Test("the notice asks to open the app")
    func lockedNotice() async {
        let bench = ReplyBench()
        bench.signIn.refuse(with: AuthStoreError.keychain(-25308))

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.posted == [ReplyNotice(.locked, for: ReplyBench.reply())])
        #expect(ReplyNotice(.locked, for: ReplyBench.reply(), in: Locale(identifier: "en")).body == "Open Stride to send your changes.")
    }

    // MARK: Running out of time

    @Test("background time that runs out keeps the note and says so, though the answer never comes")
    func timeRunsOut() async {
        let gate = RequestGate()
        let heard = HeardRequests()
        // Held in a task of its own, which the cancelled send does not let go.
        let bench = ReplyBench(heard.fixtures(hold: { _ in await Task { await gate.wait() }.value }), heard: heard)

        let sending = Task { await bench.sender.send(ReplyBench.reply()) }
        await gate.untilHeld()
        bench.background.runOut()
        // Returns while the request is still held.
        await sending.value

        #expect(bench.notices.posted == [ReplyNotice(.failed, for: ReplyBench.reply())])
        #expect(bench.keeps("Fix it."))
        #expect(bench.background.begun == 1)
        #expect(bench.background.ended == [UIBackgroundTaskIdentifier(rawValue: 7)])
        gate.open()
    }

    @Test("a send cut short by the time running out is not tried again")
    func noResendOnceCancelled() async {
        let gate = RequestGate()
        let heard = HeardRequests()
        let bench = ReplyBench(
            heard.fixtures(isOffline: { true }, hold: { _ in await gate.wait() }),
            heard: heard
        )

        let sending = Task { await bench.sender.send(ReplyBench.reply()) }
        await gate.untilHeld()
        bench.background.runOut()
        await sending.value
        gate.open()
        await settle()

        #expect(bench.keys.count == 1)
        #expect(bench.notices.posted.count == 1)
    }

    @Test("the time is given back once, after the notice was handed over")
    func timeGivenBack() async {
        let recorder = BackgroundTimeRecorder()
        var endedBefore = -1

        await recorder.time.run { 42 } then: { answer in
            #expect(answer == 42)
            endedBefore = recorder.ended.count
        }

        #expect(endedBefore == 0)
        #expect(recorder.ended.count == 1)
    }

    @Test("without extra time the note is still sent, and none is given back")
    func noTimeGranted() async {
        let recorder = BackgroundTimeRecorder(identifier: .invalid)
        var answered: Int?

        await recorder.time.run { 42 } then: { answered = $0 }

        #expect(answered == 42)
        #expect(recorder.ended.isEmpty)
    }

    // MARK: More than one reply

    /// Sends two replies whose first request is still on its way when the
    /// second is done, and then lets the first go.
    private static func overlapping(
        _ first: ReviewReply,
        _ second: ReviewReply,
        firstStatus: Int? = nil,
        firstBody: Data? = nil,
        secondIsOffline: Bool
    ) async -> ReplyBench {
        let gate = RequestGate()
        let heard = HeardRequests()
        let isFirst = OSAllocatedUnfairLock(initialState: true)
        let held = OSAllocatedUnfairLock(initialState: false)
        let bench = ReplyBench(
            heard.fixtures(
                isOffline: { held.withLock { $0 } && secondIsOffline },
                answering: { _ in firstBody },
                status: { _ in firstStatus },
                hold: { _ in
                    guard isFirst.withLock({ first in defer { first = false }; return first }) else { return }

                    held.withLock { $0 = true }
                    await gate.wait()
                    held.withLock { $0 = false }
                }
            ),
            heard: heard
        )

        let sending = Task { await bench.sender.send(first) }
        await gate.untilHeld()
        await bench.sender.send(second)
        gate.open()
        await sending.value
        return bench
    }

    @Test("a second reply for a task keeps its own note and its notice when the first one lands")
    func secondReplyKept() async {
        let bench = await Self.overlapping(ReplyBench.reply("First"), ReplyBench.reply("Second"), secondIsOffline: true)

        #expect(bench.notices.posted == [ReplyNotice(.offline, for: ReplyBench.reply())])
        #expect(bench.notices.shown == [ReplyNotice.id(taskID: 4812)])
        #expect(bench.keeps("Second"))
    }

    /// Sends a reply whose Request changes sheet opens, and takes its note,
    /// while the request is on its way, and then answers it with `status` and
    /// `body`, or the fixture's success.
    private static func takenWhileSending(
        status: Int? = nil,
        body: Data? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (bench: ReplyBench, taken: KeptReviewNote) {
        let gate = RequestGate()
        let heard = HeardRequests()
        let bench = ReplyBench(
            heard.fixtures(answering: { _ in body }, status: { _ in status }, hold: { _ in await gate.wait() }),
            heard: heard
        )
        let sending = Task { await bench.sender.send(ReplyBench.reply()) }
        await gate.untilHeld()
        let taken = bench.keptNotes.take(4812)
        gate.open()
        await sending.value
        return (bench, try #require(taken, sourceLocation: sourceLocation))
    }

    @Test("a note its sheet took while it was on its way is not kept again once it landed, edited or not", arguments: [
        "Fix it.", "Fix it all.",
    ])
    func takenNoteThatLanded(text: String) async throws {
        let (bench, taken) = try await Self.takenWhileSending()

        bench.keptNotes.putBack(taken.edited(to: text))

        #expect(bench.notices.posted.isEmpty)
        #expect(bench.kept() == nil)
    }

    @Test("a note its sheet took while it was on its way is not kept again once the review was over")
    func takenNoteOfAnOverReview() async throws {
        let (bench, taken) = try await Self.takenWhileSending(status: 409, body: ReplyBench.conflict("resubmitted"))

        bench.keptNotes.putBack(taken)

        #expect(bench.notices.posted.isEmpty)
        #expect(bench.kept() == nil)
    }

    @Test("a note its sheet took while it was on its way says nothing when it fails, and is kept when the sheet closes")
    func takenNoteThatFailed() async throws {
        let (bench, taken) = try await Self.takenWhileSending(status: 500, body: ReplyBench.json(#"{"error": "x"}"#))
        #expect(bench.notices.posted.isEmpty)
        #expect(bench.kept() == nil)

        bench.keptNotes.putBack(taken)

        #expect(bench.keeps("Fix it."))
    }

    @Test("a notice iOS gets only after its note went is taken away again", arguments: [
        "Fix it.", String(repeating: "a", count: 10_001),
    ])
    func noticeAfterItsNoteWent(text: String) async {
        let bench = ReplyBench.offline()
        bench.beforeNotice = { [keptNotes = bench.keptNotes] in _ = keptNotes.take(4812) }

        await bench.sender.send(ReplyBench.reply(text))

        #expect(bench.notices.posted.count == 1)
        #expect(bench.notices.shown.isEmpty)
    }

    /// A note kept, one whose submission is over, and one with nothing to keep.
    @Test(
        "a notice iOS gets only after a sign-out is taken away again",
        arguments: [(503, "Fix it."), (409, "Fix it."), (503, " ")]
    )
    func noticeAfterASignOut(status: Int, text: String) async {
        let bench = ReplyBench(status: status, body: ReplyBench.conflict("resubmitted"))
        bench.beforeNotice = { [keptNotes = bench.keptNotes, signIn = bench.signIn] in
            signIn.become(nil)
            await keptNotes.forget()
        }

        await bench.sender.send(ReplyBench.reply(text))

        #expect(bench.notices.posted.count == 1)
        #expect(bench.notices.shown.isEmpty)
    }

    @Test("a notice stays when a newer note for its task is kept meanwhile")
    func noticeOfANewerNote() async {
        let bench = ReplyBench.offline()
        let newer = KeptReviewNote(
            signIn: ReplyBench.signIn, taskID: 4812, requestedAt: .distantPast, text: "Newer", key: "newer"
        )
        bench.beforeNotice = { [keptNotes = bench.keptNotes] in keptNotes.keep(newer) }

        await bench.sender.send(ReplyBench.reply())

        #expect(bench.notices.shown == [ReplyNotice.id(taskID: 4812)])
        #expect(bench.keeps("Newer"))
    }

    @Test("a reply that fails while the first one's review leaves the cache keeps its notice", arguments: [nil, 404])
    func secondReplyWhileTheCacheForgets(firstStatus: Int?) async {
        let bench = ReplyBench(status: firstStatus, body: firstStatus.map { _ in ReplyBench.json(#"{"error": "Not Found"}"#) })
        let tooLong = String(repeating: "a", count: 10_001)
        let second = bench.sender
        var first = bench.sender
        first.forgetReview = { _ in await second.send(ReplyBench.reply(tooLong)) }

        await first.send(ReplyBench.reply())

        #expect(bench.notices.posted.last == ReplyNotice(.tooLong, for: ReplyBench.reply()))
        #expect(bench.notices.shown == [ReplyNotice.id(taskID: 4812)])
        #expect(bench.keeps(tooLong))
    }

    @Test("a replaced reply that fails says nothing", arguments: [500, 409])
    func replacedReplySaysNothing(status: Int) async {
        let bench = await Self.overlapping(
            ReplyBench.reply("First"), ReplyBench.reply("Second"),
            firstStatus: status, firstBody: ReplyBench.conflict("resubmitted"),
            secondIsOffline: true
        )

        #expect(bench.keeps("Second"))
        #expect(bench.notices.posted == [ReplyNotice(.offline, for: ReplyBench.reply())])
    }

    @Test("replies for two tasks each keep their note and their notice")
    func twoTasks() async {
        let bench = ReplyBench.offline()

        await bench.sender.send(ReplyBench.reply("First"))
        await bench.sender.send(ReplyBench.reply("Second", taskID: 4818))

        #expect(bench.notices.shown == [ReplyNotice.id(taskID: 4812), ReplyNotice.id(taskID: 4818)])
        #expect(bench.keeps("First", for: 4812))
        #expect(bench.keeps("Second", for: 4818))
    }
}
