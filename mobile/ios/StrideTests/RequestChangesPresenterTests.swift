import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// How a review's Request changes sheet reaches the shell, which shows it
/// outside the layout switch so a fold keeps it open, how only the review
/// that opened it closes it, and how a sign-out or a route closes it, since
/// it no longer goes with its review screen (D492, W2974).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RequestChangesPresenterTests {
    private nonisolated static let changesID = Operations.RequestMyReviewChanges.id

    @Test("a review's sheet is the one the shell shows, and goes once the changes land")
    func reviewSheetReachesTheShell() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.review(4812), on: .review)
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()

        model.openRequestChanges()
        let sheet = try #require(router.changesSheet)
        #expect(model.changesSheet === sheet)

        sheet.text = "Fix it."
        await sheet.send()

        #expect(model.changesRequested)
        #expect(router.changesSheet == nil)
    }

    @Test("a sign-out closes the sheet, so the next person never sees it")
    func signOutClosesTheSheet() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        _ = try await Self.openedSheet(on: router)

        router.follow(.signIn)

        #expect(router.changesSheet == nil)
    }

    @Test("a route opened over the sheet closes it, so the screen shows")
    func routeClosesTheSheet() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        _ = try await Self.openedSheet(on: router)

        _ = router.open(destination: .tab(.now))

        #expect(router.changesSheet == nil)
    }

    @Test("a route that closes the sheet of an unsent reply keeps its text, as it was left", arguments: ["Fix it.", "Fix it all."])
    func routeKeepsTheReply(text: String) async throws {
        let notes = KeptReviewNotes.holding()
        let router = AppRouter(api: FixtureAPI().client, keptNotes: notes)
        let sheet = try await Self.openedSheet(on: router)
        try #require(notes.holds(key: "kept-key") == false)
        sheet.text = text

        _ = router.open(destination: .tab(.now))

        #expect(router.changesSheet == nil)
        let kept = notes.take(4812)
        #expect(kept?.text == text)
        #expect((kept?.key == "kept-key") == (text == "Fix it."))
    }

    @Test("a route that closes a sheet typed by hand, or cleared, keeps nothing", arguments: [true, false])
    func routeKeepsNothingElse(typed: Bool) async throws {
        let notes = typed ? KeptReviewNotes(file: nil, signInID: { "me" }) : .holding()
        let router = AppRouter(api: FixtureAPI().client, keptNotes: notes)
        let sheet = try await Self.openedSheet(on: router)
        sheet.text = typed ? "Fix it." : " "

        _ = router.open(destination: .tab(.now))

        #expect(notes.take(4812) == nil)
    }

    @Test("a sign-out keeps no reply for the next person")
    func signOutKeepsNoReply() async throws {
        let signIn = SignInIDBox("me")
        let notes = KeptReviewNotes.holding(signInID: signIn.read)
        let router = AppRouter(api: FixtureAPI().client, keptNotes: notes)
        _ = try await Self.openedSheet(on: router)

        signIn.become(nil)
        router.follow(.signIn)

        #expect(router.changesSheet == nil)
        signIn.become("me")
        #expect(notes.take(4812) == nil)
    }

    @Test("a route opened while the changes are on their way keeps the sheet until they land")
    func routeKeepsASendingSheet() async throws {
        let gate = RequestGate()
        let router = AppRouter(api: FixtureAPI(hold: { id in if id == Self.changesID { await gate.wait() } }).client)
        let sheet = try await Self.openedSheet(on: router)
        sheet.text = "Fix it."

        let sending = Task { await sheet.send() }
        await gate.untilHeld()
        _ = router.open(destination: .tab(.now))
        #expect(router.changesSheet === sheet)

        gate.open()
        await sending.value
        #expect(router.changesSheet == nil)
    }

    @Test("a send refused after a route left the sheet still works, though the review's screen went")
    func refusalAfterARoute() async throws {
        let gate = RequestGate()
        let fixtures = FixtureAPI(
            replacing: [Self.changesID: try JSONSerialization.data(withJSONObject: ["error": "refused"])],
            statuses: [Self.changesID: 500],
            hold: { id in if id == Self.changesID { await gate.wait() } }
        )
        let router = AppRouter(api: fixtures.client)
        let sheet = try await Self.openedSheet(on: router)
        sheet.text = "Fix it."

        let sending = Task { await sheet.send() }
        await gate.untilHeld()
        _ = router.open(destination: .tab(.review))
        try #require(router.paths[.review].isEmpty)
        gate.open()
        await sending.value

        #expect(router.changesSheet === sheet)
        #expect(sheet.problem == .failed)
        #expect(sheet.canSend)
    }

    @Test("a closed sheet lets go of its review once the review's screen went")
    func closedSheetLetsGo() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        weak var review: ReviewModel?
        do {
            router.push(.review(4812), on: .review)
            let model = router.reviewModel(for: 4812, on: .review)
            review = model
            await model.load()
            model.openRequestChanges()
            try #require(router.changesSheet != nil)
        }

        _ = router.open(destination: .tab(.review))

        #expect(router.changesSheet == nil)
        #expect(review == nil)
    }

    @Test("the sheet follows the connection itself, so it says offline with the review's screen gone")
    func sheetFollowsTheConnection() async throws {
        let model = ReviewModel(taskID: 4812, api: FixtureAPI().client, connectivity: .offline)
        await model.load()
        model.openRequestChanges()
        let sheet = try #require(model.changesSheet)
        sheet.text = "Fix it."
        try #require(sheet.canSend)

        let following = Task { await sheet.followConnection() }
        for _ in 0..<100 where !sheet.isOffline {
            await Task.yield()
        }
        following.cancel()
        await following.value

        #expect(sheet.isOffline)
        #expect(sheet.canSend == false)
    }

    @Test("the sheet turns the shortcuts of every review and file off")
    func sheetTurnsTheKeysOff() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        let file = ReviewFileTarget(taskID: 4818, index: 0, filesVersion: "v1", files: [])
        #expect(router.reviewQueueKeys(for: 4818, on: .review).isShellSheetOpen == false)
        #expect(router.reviewFileKeys(for: file, on: .review).isShellSheetOpen == false)

        _ = try await Self.openedSheet(on: router)

        #expect(router.reviewQueueKeys(for: 4818, on: .review).isShellSheetOpen)
        #expect(router.reviewFileKeys(for: file, on: .review).isShellSheetOpen)
    }

    @Test("the same review open on two tabs: one's close leaves the other's sheet")
    func sameReviewOnTwoTabs() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        let sheet = try await Self.openedSheet(on: router)
        router.push(.review(4812), on: .now)
        let onNow = router.reviewModel(for: 4812, on: .now)

        onNow.changesSheet = nil

        #expect(router.changesSheet === sheet)
        #expect(onNow.changesSheet == nil)
    }

    @Test("another review's close leaves the sheet shown")
    func anotherReviewLeavesTheSheet() {
        let presenter = RequestChangesPresenter()
        let (opener, other) = (Review(), Review())
        let sheet = Self.sheet()

        presenter.show(sheet, for: opener)
        presenter.show(nil, for: other)

        #expect(presenter.sheet === sheet)
        #expect(presenter.sheet(of: opener) === sheet)
        #expect(presenter.sheet(of: other) == nil)

        presenter.show(nil, for: opener)
        #expect(presenter.sheet == nil)
    }

    @Test("a sheet closed by a swipe is no longer its review's")
    func swipeClosesForItsReview() {
        let presenter = RequestChangesPresenter()
        let (first, second) = (Review(), Review())
        presenter.show(Self.sheet(), for: first)

        // The shell's binding sets the sheet to nil when a swipe closes it.
        presenter.sheet = nil
        #expect(presenter.sheet(of: first) == nil)

        let next = Self.sheet()
        presenter.show(next, for: second)
        presenter.show(nil, for: first)
        #expect(presenter.sheet === next)
    }

    /// Opens the Review tab's review 4812 and its Request changes sheet, and
    /// returns the sheet the shell shows.
    private static func openedSheet(
        on router: AppRouter,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> RequestChangesModel {
        router.push(.review(4812), on: .review)
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        model.openRequestChanges()

        return try #require(router.changesSheet, sourceLocation: sourceLocation)
    }

    /// A stand-in for a review model: the presenter only compares owners.
    private final class Review {}

    private static func sheet() -> RequestChangesModel {
        RequestChangesModel(
            identifier: "W12",
            title: "Add the queue",
            agentName: nil,
            findings: [],
            isOffline: { false },
            send: { _ in nil }
        )
    }
}
