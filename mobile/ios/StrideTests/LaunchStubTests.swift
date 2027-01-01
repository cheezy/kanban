import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The debug launch arguments that open a review, its Request changes sheet
/// or Settings once signed in, so a UI test starts on the screen it tests
/// (W3013).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LaunchStubTests {
    private static let signIn = ["Stride", "-StrideStubSignIn", "allow"]

    // MARK: Parsing

    @Test("a stub review answers its argument's value")
    func stubReviewParses() {
        #expect(StubOpenReview(arguments: Self.signIn + ["-StrideStubOpenReview", "review"]) == .review)
        #expect(StubOpenReview(arguments: Self.signIn + ["-StrideStubOpenReview", "changes"]) == .changes)
        #expect(StubOpenReview.review.opensRequestChanges == false)
        #expect(StubOpenReview.changes.opensRequestChanges)
    }

    @Test(
        "a stub review needs a known value after its argument",
        arguments: [
            ["Stride"],
            ["Stride", "-StrideStubOpenReview"],
            ["Stride", "-StrideStubOpenReview", "settings"],
            ["Stride", "-StrideStubOpenReview", "4812"],
            ["Stride", "-StrideStubOpenReview", "Review"],
            ["Stride", "review", "-StrideStubOpenReview"],
        ]
    )
    func stubReviewNeedsValue(arguments: [String]) {
        #expect(StubOpenReview(arguments: arguments) == nil)
    }

    @Test("Settings opens only when its argument is there")
    func stubSettingsParses() {
        #expect(StubOpenSettings.isRequested(in: Self.signIn + ["-StrideStubOpenSettings"]))
        #expect(StubOpenSettings.isRequested(in: Self.signIn) == false)
        #expect(StubOpenSettings.isRequested(in: Self.signIn + ["-StrideStubSettings", "fail"]) == false)
    }

    // MARK: The router

    @Test("a stub review opens on Review once signed in, and only once")
    func stubReviewOpensAfterSignIn() {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenReview", "review"], api: nil)

        // The Sign in screen clears the shell, and the review waits through it.
        router.follow(.signIn)
        #expect(router.paths[.review].isEmpty)
        router.follow(.shell)

        #expect(router.selectedTab == .review)
        #expect(router.paths[.review] == [.review(4812)])
        // The iPad's workspace picks the same review beside the queue.
        #expect(router.reviewColumns.selection == 4812)
        #expect(router.reviewModel(for: 4812, on: .review).opensRequestChangesOnLoad == false)
        #expect(router.sheet == nil)

        // Back on the shell later, the review is not opened again.
        router.select(.now)
        router.follow(.shell)
        #expect(router.selectedTab == .now)
        #expect(router.paths[.review] == [.review(4812)])
    }

    @Test("a stub Request changes opens once the review loads, and only once")
    func stubRequestChangesOpensOnLoad() async throws {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenReview", "changes"], api: nil)
        router.follow(.shell)

        let model = router.reviewModel(for: 4812, on: .review)
        #expect(model.changesSheet == nil)
        await model.load()
        try #require(model.content != nil)
        #expect(model.changesSheet != nil)

        // Closed, the sheet stays closed through the next load.
        model.changesSheet = nil
        await model.load()
        #expect(model.changesSheet == nil)
    }

    @Test("a stub kept note fills the sheet that opens once the review loads, and only that one")
    func stubKeptNoteFillsTheSheet() async throws {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenReview", "kept"], api: nil)
        router.follow(.shell)

        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        let sheet = try #require(model.changesSheet)
        #expect(sheet.text == "Please add a test for the empty cart.")
        #expect(sheet.canSend)

        model.changesSheet = nil
        model.openRequestChanges()
        #expect(model.changesSheet?.text == "")
    }

    @Test("a stub Request changes opens an empty sheet")
    func stubRequestChangesIsEmpty() async throws {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenReview", "changes"], api: nil)
        router.follow(.shell)

        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        #expect(try #require(model.changesSheet).text == "")
    }

    @Test("a stub Request changes waits through the Sign in screen for the shell")
    func stubRequestChangesWaitsForShell() async {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenReview", "changes"], api: nil)
        router.follow(.signIn)
        #expect(router.paths[.review].isEmpty)

        router.follow(.shell)
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        #expect(model.changesSheet != nil)
    }

    @Test("an open task wins over a stub review, which then asks for no Request changes")
    func stubTaskWinsOverReview() async throws {
        let arguments = Self.signIn + ["-StrideStubOpenTask", "top", "-StrideStubOpenReview", "changes"]
        let router = AppRouter.atLaunch(arguments: arguments, api: nil)
        router.follow(.shell)
        #expect(router.selectedTab == .boards)
        #expect(router.paths[.review].isEmpty)

        // The review opened by hand later loads with no sheet.
        router.show(.review(StubOpenReview.taskID), on: .review)
        let model = router.reviewModel(for: StubOpenReview.taskID, on: .review)
        await model.load()
        try #require(model.content != nil)
        #expect(model.changesSheet == nil)
    }

    @Test("a stub review and Settings together push the review and show Settings over it")
    func stubReviewWithSettings() {
        let arguments = Self.signIn + ["-StrideStubOpenReview", "review", "-StrideStubOpenSettings"]
        let router = AppRouter.atLaunch(arguments: arguments, api: nil)
        router.follow(.shell)

        #expect(router.paths[.review] == [.review(4812)])
        #expect(router.sheet == .settings)
    }

    @Test("a stub Settings sheet opens once signed in, and only once")
    func stubSettingsOpensAfterSignIn() {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenSettings"], api: nil)

        router.follow(.signIn)
        #expect(router.sheet == nil)
        router.follow(.shell)
        #expect(router.sheet == .settings)
        #expect(router.paths[.review].isEmpty)

        router.sheet = nil
        router.follow(.shell)
        #expect(router.sheet == nil)
    }

    @Test("a stub Settings sheet never replaces the notifications prompt")
    func stubSettingsKeepsPrompt() {
        let arguments = Self.signIn + ["-StrideStubOpenSettings", "-StrideStubNotify", "grant"]
        let router = AppRouter.atLaunch(arguments: arguments, api: nil)

        router.follow(.shell)
        #expect(router.sheet == .notify)
    }

    @Test("after a stub Not now, Settings opens and offers Turn on notifications")
    func stubNotNowOffersTurnOn() async {
        let arguments = Self.signIn + ["-StrideStubOpenSettings", "-StrideStubNotify", "notnow"]
        let router = AppRouter.atLaunch(arguments: arguments, api: nil)
        router.follow(.shell)
        #expect(router.sheet == .settings)

        let access = router.settingsModel().notificationAccess
        await access.read()
        #expect(access.row == .turnOn)
        await access.turnOn()

        #expect(access.row != .turnOn)
        #expect(access.row != nil)
    }

    @Test("without a stub answer, Settings keeps the link to iOS Settings")
    func stubSettingsLinks() async {
        let router = AppRouter.atLaunch(arguments: Self.signIn + ["-StrideStubOpenSettings"], api: nil)
        router.follow(.shell)

        let access = router.settingsModel().notificationAccess
        await access.read()

        #expect(access.row != .turnOn)
        #expect(access.row != nil)
    }

    @Test("only the stub answers that show the prompt take the settings' zone away")
    func stubNotNowKeepsTheSettings() {
        let settingsID = Operations.GetMyNotificationSettings.id
        let prompt = StubNotify.pathAnswer(arguments: ["Stride", "-StrideStubNotify", "deny"])
        let notNow = StubNotify.pathAnswer(arguments: ["Stride", "-StrideStubNotify", "notnow"])

        #expect(prompt(settingsID, "")?.status == 200)
        #expect(notNow(settingsID, "") == nil)
    }

    @Test("without a stub, the shell opens on Now with no sheet")
    func noStubOpensNothing() {
        let router = AppRouter.atLaunch(arguments: Self.signIn, api: nil)

        router.follow(.shell)
        #expect(router.selectedTab == .now)
        #expect(router.paths[.review].isEmpty)
        #expect(router.sheet == nil)
    }

    // MARK: The review model

    @Test("a launch Request changes never opens on a review that is gone, nor later")
    func requestChangesSkipsGoneReview() async {
        let api = FixtureAPI(
            replacing: [Operations.GetMyReview.id: Data(#"{"error": "Not Found"}"#.utf8)],
            statuses: [Operations.GetMyReview.id: 404]
        )
        let model = ReviewModel(taskID: 4812, api: api.client)
        model.askForRequestChanges()

        await model.load()
        #expect(model.state == .unavailable)
        #expect(model.changesSheet == nil)
        #expect(model.opensRequestChangesOnLoad == false)
    }

    @Test("a launch Request changes waits while the review cannot take changes")
    func requestChangesWaitsWhileOffline() async throws {
        let model = ReviewModel(taskID: 4812, api: FixtureAPI().client, connectivity: .offline)
        model.askForRequestChanges()
        let watching = Task { await model.observe() }
        defer { watching.cancel() }
        await waitUntil { model.isOffline }

        await model.load()
        try #require(model.content != nil)
        try #require(model.canRequestChanges == false)
        #expect(model.changesSheet == nil)
        #expect(model.opensRequestChangesOnLoad)
    }

    @Test("a launch Request changes waits through a failed load")
    func requestChangesWaitsThroughFailure() async throws {
        let fails = OSAllocatedUnfairLock(initialState: true)
        let api = FixtureAPI(isOffline: { fails.withLock { $0 } })
        let model = ReviewModel(taskID: 4812, api: api.client)
        model.askForRequestChanges()

        await model.load()
        try #require(model.content == nil)
        #expect(model.changesSheet == nil)
        #expect(model.opensRequestChangesOnLoad)

        fails.withLock { $0 = false }
        await model.load()
        #expect(model.changesSheet != nil)
        #expect(model.opensRequestChangesOnLoad == false)
    }
}
