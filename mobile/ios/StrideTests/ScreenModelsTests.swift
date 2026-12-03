import Testing

@testable import Stride
@testable import StrideKit

/// How the router keeps a review's and a file's screen model while the
/// screen is on its tab's stack, so a fold of an iPhone Duo, which builds
/// every screen again, keeps the draft and the paged file (W2972).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ScreenModelsTests {
    @Test("a review on its stack keeps its model when its screen is built again")
    func reviewKept() {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.review(4818), on: .review)

        let first = router.reviewModel(for: 4818, on: .review)
        let again = router.reviewModel(for: 4818, on: .review)

        #expect(first === again)
    }

    @Test("a review that left its stack opens again with a new model")
    func reviewDroppedOffTheStack() {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.review(4818), on: .review)
        let first = router.reviewModel(for: 4818, on: .review)

        router.paths[.review] = []
        #expect(router.screenModels.count == 0)

        router.push(.review(4818), on: .review)
        let reopened = router.reviewModel(for: 4818, on: .review)

        #expect(first !== reopened)
    }

    @Test("the same review on two tabs has a model on each")
    func reviewPerTab() {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.review(4818), on: .now)
        router.push(.review(4818), on: .review)

        let onNow = router.reviewModel(for: 4818, on: .now)
        let onReview = router.reviewModel(for: 4818, on: .review)

        #expect(onNow !== onReview)
    }

    @Test("a model asked for while its route is off the stack is not kept")
    func offTheStackNotKept() {
        let router = AppRouter(api: FixtureAPI().client)

        let review = router.reviewModel(for: 4818, on: .review)
        let file = router.diffModel(for: DiffFixtures.target(index: 1), on: .review)

        #expect(router.screenModels.count == 0)
        #expect(router.reviewModel(for: 4818, on: .review) !== review)
        #expect(router.diffModel(for: DiffFixtures.target(index: 1), on: .review) !== file)
    }

    @Test("a review held sending keeps its sending state when its screen is built again, and the changes land once")
    func sendingKept() async throws {
        let changesID = Operations.RequestMyReviewChanges.id
        let heard = HeardRequests()
        let gate = RequestGate()
        defer { gate.open() }
        let fixtures = heard.fixtures(hold: { id in if id == changesID { await gate.wait() } })
        let router = AppRouter(api: fixtures.client)
        router.push(.review(4812), on: .review)
        let model = router.reviewModel(for: 4812, on: .review)
        await model.load()
        model.openRequestChanges()
        let sheet = try #require(model.changesSheet)
        sheet.text = "Fix it."

        let sending = Task { await sheet.send() }
        await gate.untilHeld()
        let rebuilt = router.reviewModel(for: 4812, on: .review)

        #expect(rebuilt === model)
        #expect(rebuilt.changesSheet?.isSending == true)
        #expect(rebuilt.isRequestingChanges)
        #expect(rebuilt.canRequestChanges == false)
        // Opened here too, before the send is awaited, or it never ends.
        gate.open()
        await sending.value

        #expect(rebuilt.changesRequested)
        #expect(heard.keys(of: changesID).count == 1)
    }

    @Test("a file screen built again keeps the file it paged to")
    func filePageKept() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        let opened = DiffFixtures.target(index: 1)
        router.push(.reviewFile(opened), on: .review)
        let model = router.diffModel(for: opened, on: .review)
        await model.load()

        await model.showNext()
        let paged = model.target.index
        let again = router.diffModel(for: opened, on: .review)

        try #require(paged != 1)
        #expect(again.target.index == paged)
    }

    @Test("Next replaces the review, so the replaced review's model goes")
    func nextReviewDropsTheModel() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.refresh()
        try #require(router.reviews.rows.compactMap(\.taskID).contains { $0 != 4818 })
        router.push(.review(4818), on: .review)
        let replaced = router.reviewModel(for: 4818, on: .review)

        router.openNextReview(after: 4818, on: .review)

        let last = try #require(router.paths[.review].last)
        guard case .review(let next) = last else {
            Issue.record("Next left \(last) on top, not a review")
            return
        }
        #expect(next != 4818)
        #expect(router.paths[.review].contains(.review(4818)) == false)
        #expect(router.screenModels.count == 0)
        let opened = router.reviewModel(for: next, on: .review)
        #expect(opened !== replaced)
        #expect(router.reviewModel(for: next, on: .review) === opened)
    }

    @Test("a sign-out drops every kept model")
    func signOutDropsModels() {
        let router = AppRouter(api: FixtureAPI().client)
        router.push(.review(4818), on: .review)
        router.push(.reviewFile(DiffFixtures.target(index: 1)), on: .review)
        _ = router.reviewModel(for: 4818, on: .review)
        _ = router.diffModel(for: DiffFixtures.target(index: 1), on: .review)
        #expect(router.screenModels.count == 2)

        router.follow(.signIn)

        #expect(router.screenModels.count == 0)
    }
}
