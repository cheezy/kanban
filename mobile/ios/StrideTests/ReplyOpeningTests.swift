import Foundation
import os
import Testing
import UserNotifications

@testable import Stride
@testable import StrideKit

/// How iOS hands a typed reply to the app, and what the notice of one that was
/// not sent opens in the shell (W3455).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReplyOpeningTests {
    private nonisolated static let push = [
        "kind": "review_requested", "task_id": "4812", "board_id": "55",
        "review_requested_at": "2026-11-18T09:30:00Z", "stride_sign_in": "me",
    ]
    private nonisolated static let target = TaskTarget(taskID: 4812, boardID: 55)
    private nonisolated static let reviewID = Operations.GetMyReview.id
    private nonisolated static let changesID = Operations.RequestMyReviewChanges.id

    // MARK: iOS's call

    /// What the delegate does with a response, in order.
    enum Step: Equatable, Sendable {
        case reply(ReviewReply)
        case sent
        case route(Route)
        case finished(onMainThread: Bool)
    }

    private static func delegate(
        _ log: OSAllocatedUnfairLock<[Step]>,
        whileSending: @escaping @MainActor () async -> Void = {}
    ) -> StrideAppDelegate {
        let delegate = StrideAppDelegate()
        delegate.receiveRoute = { route in log.withLock { $0.append(.route(route)) } }
        delegate.sendReply = { reply in
            log.withLock { $0.append(.reply(reply)) }
            await whileSending()
            log.withLock { $0.append(.sent) }
        }
        return delegate
    }

    private static func finish(
        _ log: OSAllocatedUnfairLock<[Step]>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil(sourceLocation: sourceLocation) {
            log.withLock { $0.last } == .finished(onMainThread: true)
        }
        // A second call of the completion would be a fault.
        await settle()
    }

    @Test("a typed reply is sent before iOS is answered, once, on the main thread, and opens nothing")
    func systemCallWithText() async throws {
        let log = OSAllocatedUnfairLock<[Step]>(initialState: [])
        let gate = RequestGate()
        let delegate = Self.delegate(log) { await gate.wait() }
        let response = try #require(NotificationResponseCoder.textResponse(
            action: NotificationCategories.replyAction, text: "Fix it.", push: Self.push, title: "W101 is ready for review"
        ))
        try #require(response.userText == "Fix it.")
        let reply = ReviewReply(
            review: try #require(PushedReview(userInfo: Self.push)), text: "Fix it.", identifier: "W101", taskTitle: nil
        )
        let center: any UNUserNotificationCenterDelegate = delegate

        center.userNotificationCenter?(.current(), didReceive: response) { @Sendable in
            log.withLock { $0.append(.finished(onMainThread: Thread.isMainThread)) }
        }
        await gate.untilHeld()
        await settle()
        #expect(log.withLock { $0 } == [.reply(reply)])

        gate.open()
        await Self.finish(log)
        #expect(log.withLock { $0 } == [.reply(reply), .sent, .finished(onMainThread: true)])
    }

    @Test("a reply whose push names no submission opens the review and sends nothing", arguments: [
        "review_requested_at", "stride_sign_in",
    ])
    func unreadableReply(missing: String) async throws {
        var push = Self.push
        push[missing] = nil
        let log = OSAllocatedUnfairLock<[Step]>(initialState: [])
        let delegate = Self.delegate(log)
        let response = try #require(NotificationResponseCoder.textResponse(
            action: NotificationCategories.replyAction, text: "Fix it.", push: push, title: ""
        ))

        delegate.userNotificationCenter(.current(), didReceive: response) { @Sendable in
            log.withLock { $0.append(.finished(onMainThread: Thread.isMainThread)) }
        }
        await Self.finish(log)

        #expect(log.withLock { $0 } == [.route(.review(Self.target, from: .push)), .finished(onMainThread: true)])
    }

    @Test("a tap on a push that takes a reply still opens its review", arguments: [
        UNNotificationDefaultActionIdentifier, NotificationCategories.openAction,
    ])
    func tapOnAReplyPush(action: String) {
        #expect(StrideAppDelegate.route(for: action, userInfo: Self.push) == .review(Self.target, from: .push))
    }

    @Test("while the app is on screen only its own notices show", arguments: [
        (ReplyNotice.id(taskID: 4812), true), (ReplyNotice.signInChangedID, true), ("3F2A-11", false), ("", false),
    ])
    func presentedOverTheApp(identifier: String, shows: Bool) async throws {
        let delegate = StrideAppDelegate()
        let notification = try #require(NotificationResponseCoder.notification(identifier: identifier))
        let answers = OSAllocatedUnfairLock<[UInt]>(initialState: [])

        delegate.userNotificationCenter(.current(), willPresent: notification) { @Sendable options in
            answers.withLock { $0.append(options.rawValue) }
        }

        let shown: UNNotificationPresentationOptions = [.banner, .list, .sound]
        #expect(answers.withLock { $0 } == [shows ? shown.rawValue : 0])
    }

    // MARK: The notice

    private nonisolated static let notice = Route.review(target, from: .notice)

    /// The review model the router keeps, loaded as its screen would.
    private static func shownReview(on router: AppRouter) async -> ReviewModel {
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        return model
    }

    @Test("the notice opens the review, and Request changes with the note once it has loaded")
    func opensWithTheNote() async throws {
        let notes = KeptReviewNotes.holding()
        let router = AppRouter(api: FixtureAPI().client, keptNotes: notes)

        #expect(await router.open(Self.notice) == nil)
        #expect(router.paths[.review] == [.review(4812)])
        _ = await Self.shownReview(on: router)

        let sheet = try #require(router.changesSheet)
        #expect(sheet.text == "Fix it.")
        #expect(sheet.canSend)
    }

    @Test("the notice opens the sheet over a review that already shows")
    func opensOverAShownReview() async {
        let router = AppRouter(api: FixtureAPI().client, keptNotes: .holding())
        router.show(.review(4812), on: .review)
        _ = await Self.shownReview(on: router)
        #expect(router.changesSheet == nil)

        _ = await router.open(Self.notice)

        #expect(router.changesSheet?.text == "Fix it.")
    }

    @Test("offline the review opens without the sheet, which comes with the connection")
    func waitsForTheConnection() async throws {
        let server = ReviewServer()
        server.goOffline()
        let notes = KeptReviewNotes.holding()
        let router = AppRouter(api: server.api, keptNotes: notes)

        _ = await router.open(Self.notice)
        let model = await Self.shownReview(on: router)
        #expect(router.paths[.review] == [.review(4812)])
        #expect(router.changesSheet == nil)
        #expect(notes.holds(key: "kept-key"))

        server.comeBack()
        await model.load()
        #expect(router.changesSheet?.text == "Fix it.")
    }

    @Test("the sheet never opens over New task, or once the person moved on, and the note waits", arguments: [true, false])
    func opensNothingElsewhere(overNewTask: Bool) async {
        let notes = KeptReviewNotes.holding()
        let router = AppRouter(api: FixtureAPI().client, keptNotes: notes)
        if overNewTask { router.showNewTask() }

        _ = await router.open(Self.notice)
        if overNewTask == false { router.select(.boards) }
        _ = await Self.shownReview(on: router)

        #expect(router.changesSheet == nil)
        #expect(notes.holds(key: "kept-key"))
    }

    @Test("a review decided meanwhile opens its task, and its kept note goes", arguments: [Route.Source.notice, .push])
    func decidedMeanwhile(source: Route.Source) async {
        let server = ReviewServer()
        server.answerNotFound()
        let notes = KeptReviewNotes.holding()
        let router = AppRouter(api: server.api, keptNotes: notes)

        _ = await router.open(.review(Self.target, from: source))

        #expect(router.paths[.review].contains(.review(4812)) == false)
        #expect(router.changesSheet == nil)
        #expect(notes.holds(key: "kept-key") == false)
    }

    @Test("a push or a link opens the review without the sheet, and the note waits for Request changes", arguments: [
        Route.Source.push, .link,
    ])
    func otherSourcesOpenNoSheet(source: Route.Source) async {
        let notes = KeptReviewNotes.holding()
        let router = AppRouter(api: FixtureAPI().client, keptNotes: notes)

        _ = await router.open(.review(Self.target, from: source))
        let model = await Self.shownReview(on: router)
        #expect(router.changesSheet == nil)
        #expect(notes.holds(key: "kept-key"))

        model.openRequestChanges()
        #expect(router.changesSheet?.text == "Fix it.")
    }

    @Test("a widget's address never opens the sheet, whatever it carries")
    func widgetAddress() throws {
        let address = try #require(URL(
            string: "stride-widget://decision?kind=review_requested&task_id=4812&board_id=55&stride_request_changes=1"
        ))

        #expect(Route(url: address) == .review(Self.target, from: .push))
    }
}
