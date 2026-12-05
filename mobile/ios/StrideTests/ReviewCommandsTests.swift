import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The review shortcuts J, K, F, A and R: where J and K move, which are on
/// for a review, what each does, that every one is off while a sheet is
/// open, and that a review a screen or tab hides offers none (W2818).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReviewCommandsTests {
    /// A review model with Approve on, as the approve flow's tests load it.
    private static func approvable(
        _ fixtures: FixtureAPI = FixtureAPI(),
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> ReviewModel {
        let api = fixtures.client
        let model = ReviewModel(taskID: 4812, api: api, approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match))
        await model.load()
        try #require(model.canApprove, sourceLocation: sourceLocation)
        return model
    }

    /// The router's J and K for a review between two others, unless told otherwise.
    private static func keys(
        _ neighbours: ReviewNeighbours = ReviewNeighbours(of: 2, in: [1, 2, 3]),
        taskID: Int = 2,
        isShellSheetOpen: Bool = false,
        isCovered: Bool = false,
        move: @escaping (ReviewShortcut) -> Void = { _ in }
    ) -> ReviewQueueKeys {
        ReviewQueueKeys(taskID: taskID, neighbours: neighbours, isShellSheetOpen: isShellSheetOpen, isCovered: isCovered, move: move)
    }

    /// What `model` hands the menu: nil for a review out of sight.
    private static func offered(
        _ model: ReviewModel,
        keys: ReviewQueueKeys? = nil,
        canPage: Bool = true,
        approve: @escaping () -> Void = {},
        nextFile: @escaping () -> Void = {}
    ) -> ReviewShortcuts? {
        model.shortcuts(keys: keys ?? Self.keys(), canPage: canPage, approve: approve, nextFile: nextFile)
    }

    /// The shortcuts of a review in sight.
    private static func shortcuts(
        _ model: ReviewModel,
        keys: ReviewQueueKeys? = nil,
        canPage: Bool = true,
        approve: @escaping () -> Void = {},
        nextFile: @escaping () -> Void = {},
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> ReviewShortcuts {
        let value = offered(model, keys: keys, canPage: canPage, approve: approve, nextFile: nextFile)
        return try #require(value, "a review in sight offered no shortcuts", sourceLocation: sourceLocation)
    }

    @Test(
        "J and K find the reviews either side, and stop at the queue's ends",
        arguments: [
            (2, [1, 2, 3], Int?(1), Int?(3)),
            (1, [1, 2, 3], nil, 2),
            (3, [1, 2, 3], 2, nil),
            (7, [1, 2, 3], nil, 1),
            (1, [1], nil, nil),
            (1, [], nil, nil),
        ]
    )
    func neighbours(taskID: Int, queue: [Int], previous: Int?, next: Int?) {
        let neighbours = ReviewNeighbours(of: taskID, in: queue)

        #expect(neighbours.target(.previous) == previous)
        #expect(neighbours.target(.next) == next)
        #expect(neighbours.target(.nextFile) == nil)
    }

    @Test("J and K move the selection, in place of the review shown")
    func moveSelection() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.reviews.load()
        try #require(router.reviews.rows.compactMap(\.taskID) == [4812, 4818, 4821])
        router.select(.review)

        router.selectReview(4812)
        // Two reviews outside the queue have the same neighbours, so only
        // the review's own id tells their keys apart.
        #expect(router.reviewQueueKeys(for: 9001, on: .now) != router.reviewQueueKeys(for: 9002, on: .now))
        router.moveReview(from: 4812, .next, on: .review)
        #expect(router.paths[.review] == [.review(4818)])

        router.reviewQueueKeys(for: 4818, on: .review).move(.next)
        #expect(router.paths[.review] == [.review(4821)])

        router.moveReview(from: 4821, .previous, on: .review)
        #expect(router.paths[.review] == [.review(4818)])
    }

    @Test("J at the end of the queue and K at its start leave the review shown")
    func endsOfTheQueue() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.reviews.load()
        try #require(router.reviews.rows.compactMap(\.taskID) == [4812, 4818, 4821])

        router.push(.review(4821), on: .now)
        #expect(router.reviewQueueKeys(for: 4821, on: .now).isCovered == false)
        router.moveReview(from: 4821, .next, on: .now)
        #expect(router.paths[.now] == [.review(4821)])

        router.select(.review)
        router.selectReview(4812)
        #expect(router.reviewQueueKeys(for: 4812, on: .review).isCovered == false)
        router.moveReview(from: 4812, .previous, on: .review)
        #expect(router.paths[.review] == [.review(4812)])
    }

    @Test("a sheet over the app turns the shortcuts off")
    func shellSheet() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.reviews.load()
        #expect(router.reviewQueueKeys(for: 4818, on: .review).isShellSheetOpen == false)

        router.showNewTask()

        #expect(router.reviewQueueKeys(for: 4818, on: .review).isShellSheetOpen)
    }

    @Test("a file screen pushed over the review takes its shortcuts away, and J moves nothing")
    func coveredReview() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.reviews.load()
        try #require(router.reviews.rows.compactMap(\.taskID) == [4812, 4818, 4821])
        router.select(.review)
        router.selectReview(4818)
        #expect(router.reviewQueueKeys(for: 4818, on: .review).isCovered == false)

        let file = AppRoute.reviewFile(ReviewFileTarget(taskID: 4818, index: 0, filesVersion: "v1", files: []))
        router.push(file, on: .review)
        let keys = router.reviewQueueKeys(for: 4818, on: .review)
        keys.move(.next)
        router.moveReview(from: 4818, .previous, on: .review)

        #expect(keys.isCovered)
        #expect(router.paths[.review] == [.review(4818), file])
        let model = try await Self.approvable()
        #expect(Self.offered(model, keys: keys) == nil)
    }

    @Test("a review on a tab that is not shown offers no shortcuts, and J moves nothing, while the shown one does")
    func hiddenTab() async throws {
        let router = AppRouter(api: FixtureAPI().client)
        await router.reviews.load()
        try #require(router.reviews.rows.compactMap(\.taskID) == [4812, 4818, 4821])
        router.push(.review(4818), on: .now)
        #expect(router.reviewQueueKeys(for: 4818, on: .now).isCovered == false)

        router.select(.review)
        let keys = router.reviewQueueKeys(for: 4818, on: .now)
        keys.move(.next)

        #expect(keys.isCovered)
        #expect(router.paths[.now] == [.review(4818)])
        let model = try await Self.approvable()
        #expect(Self.offered(model, keys: keys) == nil)

        router.selectReview(4818)
        #expect(Self.offered(model, keys: router.reviewQueueKeys(for: 4818, on: .review)) != nil)
    }

    @Test("every shortcut is on for an approvable review with neighbours and files to page", arguments: ReviewShortcut.allCases)
    func allOn(_ shortcut: ReviewShortcut) async throws {
        let shortcuts = try Self.shortcuts(try await Self.approvable())

        #expect(shortcuts.isEnabled(shortcut))
        #expect(shortcuts.taskID == 2)
    }

    @Test("J and K move through the router, F pages, A approves through the screen and R opens Request changes")
    func routes() async throws {
        let model = try await Self.approvable()
        let log = OSAllocatedUnfairLock<[String]>(initialState: [])
        let shortcuts = try Self.shortcuts(
            model,
            keys: Self.keys { shortcut in log.withLock { $0.append("move \(shortcut)") } },
            approve: { log.withLock { $0.append("approve") } },
            nextFile: { log.withLock { $0.append("next file") } }
        )

        for shortcut in ReviewShortcut.allCases {
            shortcuts.run(shortcut)
        }

        #expect(log.withLock { $0 } == ["move next", "move previous", "next file", "approve"])
        #expect(model.changesSheet != nil, "R did not open Request changes")
    }

    @Test("F is off on the review screen, which lists its files as rows")
    func phoneHasNoPaging() async throws {
        let model = try await Self.approvable()
        let shortcuts = try #require(model.shortcuts(keys: Self.keys()) {})

        #expect(shortcuts.isEnabled(.nextFile) == false)
        #expect(shortcuts.isEnabled(.approve))
    }

    @Test("F in the workspace shows the next file beside the spec")
    func workspacePages() async throws {
        let router = AppRouter(api: FixtureAPI().client, approvals: StubApprovalSigning.match)
        router.select(.review)
        router.selectReview(4812)
        let model = router.reviewWorkspaceModel(for: 4812)
        await model.load()
        let diff = try #require(model.diff)
        let first = diff.target.index
        let shortcuts = try #require(model.shortcuts(keys: router.reviewQueueKeys(for: 4812, on: .review)) {})
        try #require(model.canPage)
        #expect(shortcuts.isEnabled(.nextFile))

        shortcuts.run(.nextFile)
        await waitUntil { diff.target.index != first }

        #expect(diff.target.index != first)
        #expect(model.shownFileIndex == diff.target.index)
    }

    @Test("F is off in the workspace once its review went")
    func workspaceStopsPagingAGoneReview() async throws {
        let server = ReviewServer()
        let router = AppRouter(api: server.api, approvals: StubApprovalSigning.match)
        router.select(.review)
        router.selectReview(4812)
        let model = router.reviewWorkspaceModel(for: 4812)
        await model.load()
        try #require(model.canPage)

        server.answerNotFound()
        await model.review.reload()
        try #require(model.showsReview == false)

        #expect(model.canPage == false, "F pages a file the workspace no longer shows")
        let shortcuts = try #require(model.shortcuts(keys: router.reviewQueueKeys(for: 4812, on: .review)) {})
        #expect(shortcuts.isEnabled(.nextFile) == false)
    }

    @Test("F is off with one file, and J and K at the queue's ends")
    func pagingAndEnds() async throws {
        let model = try await Self.approvable()

        let first = try Self.shortcuts(model, keys: Self.keys(ReviewNeighbours(of: 1, in: [1, 2])), canPage: false)
        #expect(first.isEnabled(.nextFile) == false)
        #expect(first.isEnabled(.previous) == false)
        #expect(first.isEnabled(.next))

        let last = try Self.shortcuts(model, keys: Self.keys(ReviewNeighbours(of: 2, in: [1, 2])))
        #expect(last.isEnabled(.next) == false)
        #expect(last.isEnabled(.previous))
    }

    @Test("A is disabled for a guarded review")
    func guarded() async throws {
        let review = try DecisionFixtures.reviewData { $0["approvable_here"] = false }
        let api = FixtureAPI(replacing: [Operations.GetMyReview.id: review]).client
        let model = ReviewModel(taskID: 4812, api: api, approvals: ApproveFlow(api: api, signer: StubApprovalSigning.match))
        await model.load()
        try #require(model.content?.approvableHere == false)

        let shortcuts = try Self.shortcuts(model)

        #expect(shortcuts.isEnabled(.approve) == false)
        #expect(shortcuts.isEnabled(.requestChanges))
    }

    @Test("A and R are disabled for an offline review")
    func offline() async throws {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = try await Self.approvable(FixtureAPI(isOffline: { isOffline.withLock { $0 } }))
        isOffline.withLock { $0 = true }
        await model.load()
        try #require(model.isOffline)

        let shortcuts = try Self.shortcuts(model)

        #expect(shortcuts.isEnabled(.approve) == false)
        #expect(shortcuts.isEnabled(.requestChanges) == false)
    }

    @Test("every shortcut is off while Request changes or a sheet over the app is open", arguments: ReviewShortcut.allCases)
    func sheets(_ shortcut: ReviewShortcut) async throws {
        let model = try await Self.approvable()
        let overApp = try Self.shortcuts(model, keys: Self.keys(isShellSheetOpen: true))

        model.openRequestChanges()
        try #require(model.changesSheet != nil)
        let changes = try Self.shortcuts(model)

        #expect(overApp.isEnabled(shortcut) == false)
        #expect(changes.isEnabled(shortcut) == false)
    }

    @Test("two shortcut values with the same keys on are equal, whatever they do, so the screen settles")
    func equalByState() async throws {
        let model = try await Self.approvable()

        #expect(try Self.shortcuts(model, approve: {}) == Self.shortcuts(model, approve: {}))
        #expect(Self.keys() == Self.keys { _ in })
    }

    /// The fields `ReviewShortcuts.==` compares.
    enum ShortcutsField: CaseIterable {
        case owner, taskID, neighbours, canPage, canApprove, canRequestChanges, isBlocked
    }

    /// A model's stand-in, for a value's owner.
    private final class Owner: Sendable {}

    @Test("shortcut values that differ in one field are not equal", arguments: ShortcutsField.allCases)
    func unequalShortcuts(_ field: ShortcutsField) {
        let first = Owner()
        let second = Owner()
        func value(changing changed: ShortcutsField?) -> ReviewShortcuts {
            ReviewShortcuts(
                owner: ObjectIdentifier(changed == .owner ? second : first),
                taskID: changed == .taskID ? 3 : 2,
                neighbours: ReviewNeighbours(of: changed == .neighbours ? 3 : 2, in: [1, 2, 3]),
                canPage: changed != .canPage,
                canApprove: changed != .canApprove,
                canRequestChanges: changed != .canRequestChanges,
                isBlocked: changed == .isBlocked
            ) { _ in }
        }

        #expect(value(changing: nil) != value(changing: field))
    }

    /// The fields `ReviewQueueKeys.==` compares.
    enum KeysField: CaseIterable {
        case taskID, neighbours, isShellSheetOpen, isCovered
    }

    @Test("J and K values that differ in one field are not equal", arguments: KeysField.allCases)
    func unequalKeys(_ field: KeysField) {
        let changed = Self.keys(
            ReviewNeighbours(of: field == .neighbours ? 3 : 2, in: [1, 2, 3]),
            taskID: field == .taskID ? 3 : 2,
            isShellSheetOpen: field == .isShellSheetOpen,
            isCovered: field == .isCovered
        )

        #expect(Self.keys() != changed)
    }

    @Test("a shortcut runs only while it is on")
    func runs() {
        let ran = OSAllocatedUnfairLock<[ReviewShortcut]>(initialState: [])
        let owner = Owner()
        let shortcuts = ReviewShortcuts(
            owner: ObjectIdentifier(owner),
            taskID: 1,
            neighbours: ReviewNeighbours(of: 1, in: [1, 2]),
            canPage: false,
            canApprove: true,
            canRequestChanges: true,
            isBlocked: false
        ) { shortcut in
            ran.withLock { $0.append(shortcut) }
        }

        for shortcut in ReviewShortcut.allCases {
            shortcuts.run(shortcut)
        }

        #expect(ran.withLock { $0 } == [.next, .approve, .requestChanges])
    }

    @Test("the footer lists J and K together, then F, A and R, with the menu's names")
    func footer() {
        let items = ReviewShortcutFooterItem.all

        #expect(items.map(\.caps) == [["J", "K"], ["F"], ["A"], ["R"]])
        let english = Locale(identifier: "en")
        #expect(items.map { $0.title.resolved(in: english) } == [
            "Next and previous review", "Next file", "Approve", "Request changes",
        ])
        #expect(ReviewShortcut.allCases.map(\.key) == ["j", "k", "f", "a", "r"])
    }

    @Test("F on the file screen pushed over a review shows the next file, and J, K, A and R are off")
    func phoneFilePages() async throws {
        let router = AppRouter(api: FixtureAPI().client, approvals: StubApprovalSigning.match)
        router.select(.review)
        router.selectReview(4812)
        let target = DiffFixtures.target(index: 1)
        router.push(.reviewFile(target), on: .review)
        let model = router.diffModel(for: target, on: .review)
        let value = model.shortcuts(keys: router.reviewFileKeys(for: target, on: .review))
        let shortcuts = try #require(value, "the file screen on top offered no shortcuts")
        #expect(shortcuts.isEnabled(.nextFile))
        #expect(ReviewShortcut.allCases.filter(shortcuts.isEnabled) == [.nextFile])

        shortcuts.run(.nextFile)
        await waitUntil { model.target.index != 1 }

        // The image has no stored diff, so Next skips it and wraps.
        #expect(model.target.index == 0)
    }

    @Test("F is off on a file screen with no other file to show")
    func phoneFileAlone() throws {
        let files = [DiffFixtures.files[0], DiffFixtures.files[2]]
        let model = DiffModel(target: DiffFixtures.target(index: 0, files: files), api: FixtureAPI().client)
        let shortcuts = try #require(model.shortcuts(keys: .shown))

        #expect(shortcuts.isEnabled(.nextFile) == false)
    }

    @Test("a file screen out of sight offers no shortcuts, and a sheet over the app turns F off")
    func phoneFileCovered() throws {
        let router = AppRouter(api: FixtureAPI().client, approvals: StubApprovalSigning.match)
        router.select(.review)
        router.selectReview(4812)
        let target = DiffFixtures.target(index: 1)
        router.push(.reviewFile(target), on: .review)
        let model = router.diffModel(for: target, on: .review)
        #expect(router.reviewFileKeys(for: target, on: .review).isCovered == false)

        router.showNewTask()
        let blocked = try #require(model.shortcuts(keys: router.reviewFileKeys(for: target, on: .review)))
        #expect(blocked.isEnabled(.nextFile) == false)
        router.sheet = nil

        router.select(.now)
        #expect(model.shortcuts(keys: router.reviewFileKeys(for: target, on: .review)) == nil)

        router.select(.review)
        router.push(.review(4818), on: .review)
        #expect(model.shortcuts(keys: router.reviewFileKeys(for: target, on: .review)) == nil)
    }
}
