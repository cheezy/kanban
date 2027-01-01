import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// What a reply's push says about it, and what the notice of one that was not
/// sent says and opens (W3455).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReplyNoticeTests {
    private nonisolated static let review = Route.review(TaskTarget(taskID: 4812, boardID: 55), from: .push)
    private nonisolated static let sheet = Route.review(TaskTarget(taskID: 4812, boardID: 55), from: .notice)
    private nonisolated static let now = Route.now(card: nil)

    /// How a reply ended, what the notice says and what a tap on it opens.
    struct Wording: Sendable, CustomTestStringConvertible {
        let outcome: ReplyOutcome
        let body: String
        let opens: Route
        var showsTaskTitle = true

        var testDescription: String { "\(outcome)" }
    }

    private nonisolated static let wordings = [
        Wording(
            outcome: .offline,
            body: "There was no connection. Your text is kept. Open it to send it again.",
            opens: sheet
        ),
        Wording(outcome: .failed, body: "The changes couldn't be sent. Your text is kept. Open it to send it again.", opens: sheet),
        Wording(
            outcome: .problem(.failed),
            body: "The changes couldn't be sent. Your text is kept. Open it to send it again.",
            opens: sheet
        ),
        Wording(outcome: .locked, body: "Open Stride to send your changes.", opens: sheet),
        Wording(outcome: .empty, body: "The text was empty. Write what needs to change.", opens: sheet),
        Wording(
            outcome: .tooLong,
            body: "A note can be up to 10,000 characters. Your text is kept. Open it to shorten it.",
            opens: sheet
        ),
        Wording(
            outcome: .signInChanged,
            body: "Your sign-in changed after this review arrived, so your text was not sent.",
            opens: now,
            showsTaskTitle: false
        ),
        Wording(
            outcome: .conflict(.resubmitted),
            body: "The agent sent a new version. Open the review to see it.",
            opens: review
        ),
        // The review screen's own words for the same answers.
        Wording(outcome: decided(by: nil, .approved), body: "Someone else decided this review.", opens: review),
        Wording(outcome: decided(by: "Ana", .approved), body: "Ana approved this.", opens: review),
        Wording(outcome: decided(by: "Ana", .changesRequested), body: "Ana requested changes.", opens: review),
        Wording(outcome: decided(by: "Ana", .other), body: "Ana decided this review.", opens: review),
        // Its task, not its review, which would say "Already decided".
        Wording(
            outcome: .conflict(.noLongerWaiting),
            body: "This review is no longer waiting for you.",
            opens: .task(TaskTarget(taskID: 4812, boardID: 55), from: .push)
        ),
        Wording(outcome: .gone, body: "This task is no longer on your boards.", opens: review, showsTaskTitle: false),
        Wording(
            outcome: .problem(.planRequired),
            body: "The app is part of the Organization plan",
            opens: review
        ),
        Wording(outcome: .problem(.notAllowed), body: "You can no longer change this task.", opens: sheet),
        Wording(
            outcome: .problem(.refused),
            body: "Stride did not accept this note. Remove any unusual characters and send it again.",
            opens: sheet
        ),
    ]

    private nonisolated static func decided(by name: String?, _ decision: ReviewDecision) -> ReplyOutcome {
        .conflict(.alreadyDecided(by: name, decision: decision, at: nil))
    }

    @Test("a notice says which task, why, and opens where the person goes on", arguments: wordings)
    func wording(wording: Wording) {
        let notice = ReplyNotice(wording.outcome, for: ReplyBench.reply(), in: Locale(identifier: "en"))

        #expect(notice.title == "Changes for W101 not sent")
        #expect(notice.body == wording.body)
        #expect(notice.subtitle == (wording.showsTaskTitle ? "Add a sign-in screen" : nil))
        #expect(ReplyNotice.route(notice.userInfo) == wording.opens)
    }

    @Test("no notice shows a task title when the push had none, or ever holds the note", arguments: wordings)
    func holdsNoNote(wording: Wording) {
        let note = "Move the query into Organizations."
        let notice = ReplyNotice(wording.outcome, for: ReplyBench.reply(note, taskTitle: nil))

        #expect(notice.subtitle == nil)
        let holdsTheNote = ([notice.title, notice.body] + notice.userInfo.values).contains { $0.contains(note) }
        #expect(holdsTheNote == false)
    }

    @Test("a notice reads in the person's language", arguments: [
        ("de", "Änderungen für W101 nicht gesendet"), ("ja", "W101 の変更依頼は送信されませんでした"),
    ])
    func translated(locale: String, title: String) {
        let notice = ReplyNotice(.offline, for: ReplyBench.reply(), in: Locale(identifier: locale))

        #expect(notice.title == title)
        #expect(notice.body.contains("connection") == false)
    }

    @Test("a later notice for a task takes the earlier one's place, and the sign-in's stays beside it")
    func ids() {
        let reply = ReplyBench.reply()

        #expect(ReplyNotice(.offline, for: reply).id == ReplyNotice(.locked, for: reply).id)
        #expect(ReplyNotice(.offline, for: reply).id != ReplyNotice(.offline, for: ReplyBench.reply(taskID: 4818)).id)
        #expect(ReplyNotice(.signInChanged, for: reply).id == ReplyNotice.signInChangedID)
    }

    @Test("a sign-out takes the notices about tasks away, and leaves pushes and the sign-in's notice")
    func withdrawnAtSignOut() {
        let ids = ["3F2A", ReplyNotice.id(taskID: 4812), ReplyNotice.signInChangedID, ReplyNotice.id(taskID: 4818)]

        #expect(ReplyNotices.withdrawnAtSignOut(ids) == [ReplyNotice.id(taskID: 4812), ReplyNotice.id(taskID: 4818)])
    }

    @Test("only a review's notice opens the sheet, never a push of another kind that asks for it")
    func otherKindsOpenNoSheet() {
        var push = ReplyNotice(.offline, for: ReplyBench.reply()).userInfo
        push["kind"] = "goal_completed"

        #expect(ReplyNotice.route(push) == .goal(4812, boardID: nil))
    }

    // MARK: What the push says

    private nonisolated static let push = [
        "kind": "review_requested", "task_id": "4812", "board_id": "55",
        "review_requested_at": "2026-11-18T09:30:00Z", "stride_sign_in": "sign-in-1",
    ]

    private static func reply(
        action: String = NotificationCategories.replyAction,
        text: String? = "Fix it.",
        push: [String: String] = push,
        title: String = "W101 is ready for review",
        body: String = ""
    ) -> ReviewReply? {
        ReviewReply(action: action, text: text, userInfo: push, title: title, body: body)
    }

    @Test("the task is named as the push names it, in any language, and by its number otherwise", arguments: [
        ("W101 is ready for review", "W101"), ("D42 ist bereit zur Prüfung", "D42"), ("G7のレビュー", "G7"),
        ("#4812 is ready for review", "#4812"), ("Ready for review", "#4812"), ("", "#4812"),
    ])
    func identifier(title: String, identifier: String) throws {
        #expect(try #require(Self.reply(title: title)).identifier == identifier)
    }

    @Test("the task's title is the text's first line, unless that may be a count", arguments: [
        ("Add a sign-in screen\n3 of 4 criteria met\n1 flagged file", "Add a sign-in screen"),
        ("Add a sign-in screen", "Add a sign-in screen"),
        ("3 of 4 criteria met\n1 flagged file", nil),
        ("", nil),
    ] as [(String, String?)])
    func taskTitle(body: String, title: String?) throws {
        #expect(try #require(Self.reply(body: body)).taskTitle == title)
    }

    @Test("only the reply's own action is a reply", arguments: [NotificationCategories.openAction, "approve", ""])
    func otherActions(action: String) {
        #expect(Self.reply(action: action) == nil)
    }

    @Test("a response with no text is no reply")
    func noText() {
        #expect(Self.reply(text: nil) == nil)
    }

    @Test("a push that lacks the time, the sign-in or an id offers no reply", arguments: [
        "review_requested_at", "stride_sign_in", "task_id", "board_id", "kind",
    ])
    func unreadable(missing: String) {
        var push = Self.push
        push[missing] = nil

        #expect(Self.reply(push: push) == nil)
    }

    @Test("a reply and a kept note print without their text")
    func redacted() throws {
        let note = "Move the query into Organizations."
        let reply = ReplyBench.reply(note)
        let kept = KeptReviewNote(signIn: "s", taskID: 1, requestedAt: .distantPast, text: note, key: "k")

        for printed in ["\(reply)", String(reflecting: reply), "\(kept)", String(reflecting: kept)] {
            #expect(printed.contains("redacted"))
            let holdsTheNote = printed.contains(note)
            #expect(holdsTheNote == false)
        }
        var dumped = ""
        dump(reply, to: &dumped)
        dump(kept, to: &dumped)
        let holdsTheNote = dumped.contains(note)
        #expect(holdsTheNote == false)
    }
}
