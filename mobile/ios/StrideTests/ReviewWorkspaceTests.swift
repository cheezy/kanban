import Foundation
import os
import Testing
import UIKit

@testable import Stride
@testable import StrideKit

/// The iPad review workspace (design TabletReview, W2817): the queue's
/// selection, the spec beside the first file, a file picked in the spec,
/// approval of a large change a tablet may approve, and the empty detail.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReviewWorkspaceTests {
    private nonisolated static let approveID = Operations.ApproveMyReview.id
    private static let en = Locale(identifier: "en")

    /// A router on the fixtures, signing approvals with a matching face.
    private static func router(_ fixtures: FixtureAPI = FixtureAPI()) -> AppRouter {
        AppRouter(api: fixtures.client, approvals: StubApprovalSigning.match)
    }

    /// The workspace for `taskID`, loaded, as the router makes it.
    private static func loaded(
        _ taskID: Int = 4812,
        on router: AppRouter,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> ReviewWorkspaceModel {
        router.select(.review)
        router.selectReview(taskID)
        let model = router.reviewWorkspaceModel(for: taskID)
        await model.load()
        try #require(model.review.state == .review, sourceLocation: sourceLocation)
        return model
    }

    // MARK: - The four the task names

    @Test("selecting a review shows spec and first file")
    func selectingShowsSpecAndFirstFile() async throws {
        let router = Self.router()
        let model = try await Self.loaded(on: router)

        #expect(router.reviewDetail == .review(4812))
        let content = try #require(model.review.content)
        #expect(content.specSections == [.summary, .criteria, .verdicts, .checks, .files])
        #expect(content.criteria.count == 2)
        #expect(content.criteria.allSatisfy { $0.status == .met })
        let diff = try #require(model.diff, "no file beside the spec")
        let first = try #require(model.firstFile)
        #expect(diff.target == first)
        #expect(first.index == content.files.compactMap(\.index).first, "the first file is not the list's first with a diff")
        #expect(diff.state == .file)
        #expect(model.shownFileIndex == first.index)
        #expect(router.reviewWorkspaceModel(for: 4812) === model, "the router made a second workspace for the same review")
    }

    /// The device class goes with the token exchange at sign-in, the
    /// sign-in that registers the approval key, from the device's idiom: an
    /// iPad's says tablet, and the server's `approvable_here` then lets it
    /// approve a large change.
    @Test("approval sends device_class tablet")
    func approvalSendsTabletClass() async throws {
        let heard = HeardRequests()
        let services = SignInServices(
            store: MemorySignInStore(),
            api: heard.fixtures().client,
            keyMaker: StubApprovalKeyMaker(),
            device: DeviceDetails(name: "Pat's iPad", deviceClass: DeviceDetails.deviceClass(for: .pad))
        )

        try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .allow))

        let bodies = heard.bodies(of: Operations.OauthToken.id)
        try #require(bodies.count == 1, "the token exchange was not sent once")
        let body = try #require(bodies.first ?? nil)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["device_class"] as? String == "tablet")
    }

    @Test("an iPad is a tablet and every other device a phone", arguments: [
        (UIUserInterfaceIdiom.pad, DeviceDetails.DeviceClass.tablet),
        (.phone, .phone),
        (.unspecified, .phone),
    ])
    func deviceClass(idiom: UIUserInterfaceIdiom, expected: DeviceDetails.DeviceClass) {
        #expect(DeviceDetails.deviceClass(for: idiom) == expected)
    }

    /// The server alone decides from the device it recorded at sign-in, so
    /// the approval itself names no class.
    @Test("the approval carries no device_class")
    func approvalCarriesNoClass() async throws {
        let heard = HeardRequests()
        let router = Self.router(heard.fixtures(replacing: try FixtureAPI.largeReviewOnTablet))
        let model = try await Self.loaded(on: router)

        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))

        let bodies = heard.bodies(of: Self.approveID)
        try #require(bodies.count == 1, "the approval was not sent once")
        let body = try #require(bodies.first ?? nil)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let carriesClass = sent.keys.contains("device_class")
        #expect(carriesClass == false, "the approval decided the device class itself")
    }

    @Test("a 14-file review can be approved")
    func fourteenFilesCanBeApproved() async throws {
        let heard = HeardRequests()
        let router = Self.router(heard.fixtures(replacing: try FixtureAPI.largeReviewOnTablet))
        let model = try await Self.loaded(on: router)
        let content = try #require(model.review.content)
        try #require(content.files.count == 14)

        #expect(model.review.approvableHere)
        #expect(model.review.largeChange == nil, "the large-change notice shows on a tablet")
        #expect(model.review.canApprove)
        #expect(model.showsApprovalNote)

        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))

        #expect(heard.operations.contains(Self.approveID))
        #expect(model.review.approved != nil, "the review was not approved")
        #expect(model.review.approvedMessage(in: Self.en) != nil)
        #expect(model.showsApprovalNote == false)
    }

    @Test("a large change this device may not approve shows the notice, not the Face ID note")
    func largeChangeNotApprovableHere() async throws {
        let model = try await Self.loaded(on: Self.router(FixtureAPI(replacing: try FixtureAPI.largeReview)))

        #expect(model.review.approvableHere == false)
        #expect(model.review.largeChange != nil, "no large-change notice")
        #expect(model.showsApprovalNote == false, "the spec says Approve asks for Face ID where it cannot approve")
    }

    @Test("the spec and file show only once the review has loaded")
    func showsReviewOnceLoaded() async {
        let router = Self.router()
        router.select(.review)
        router.selectReview(4812)
        let model = router.reviewWorkspaceModel(for: 4812)
        #expect(model.showsReview == false, "a review still loading shows its spec")
        #expect(model.layout(width: 820, isAccessibilitySize: false) == .stacked, "a review still loading lays out two columns")

        await model.load()

        #expect(model.showsReview)
        #expect(model.layout(width: 820, isAccessibilitySize: false) == .sideBySide)
        #expect(model.layout(width: 820, isAccessibilitySize: true) == .stacked)
    }

    @Test("empty queue shows the empty detail")
    func emptyQueueShowsEmptyDetail() async {
        let router = Self.router(FixtureAPI(replacing: FixtureAPI.emptyReviewQueue))
        #expect(router.reviewDetail == .pick, "an unloaded queue said it was empty")

        await router.reviews.load()

        #expect(router.reviews.state == .empty)
        #expect(router.reviewDetail == .empty)
    }

    // MARK: - Selection

    @Test("a queue with reviews and none picked asks for one")
    func noSelectionAsks() async {
        let router = Self.router()
        await router.reviews.load()

        #expect(router.reviewDetail == .pick)
    }

    /// The edge case "A decided review selected": after the approval the
    /// review stays in the detail, with its toast and Next, while other
    /// reviews wait, until the person presses Next.
    @Test("a decided review stays selected until Next")
    func decidedReviewStaysSelected() async throws {
        let router = Self.router()
        await router.reviews.load()
        let model = try await Self.loaded(on: router)

        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.review.isDecided)

        // Other reviews wait, so the workspace keeps the decided review.
        #expect(router.closableDecidedReview == nil)
        router.closeDecidedReviewIfQueueEmpty()
        #expect(router.reviewDetail == .review(4812))
        router.openNextReview(after: 4812, on: .review)
        #expect(router.reviewDetail == .review(4818))
    }

    // MARK: - The last review decided (W3035)

    /// A router whose queue answers with what `queue` holds.
    private static func router(queue: ReviewQueueSwitch) -> AppRouter {
        router(FixtureAPI(answering: { id in queue.answer(id) }))
    }

    /// The review 4812, the queue's only one, loaded in the workspace.
    private static func onlyReview(
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (AppRouter, ReviewQueueSwitch, ReviewWorkspaceModel) {
        let queue = try ReviewQueueSwitch(holding: [4812], sourceLocation: sourceLocation)
        let router = Self.router(queue: queue)
        await router.reviews.load()
        try #require(router.reviews.rows.compactMap(\.taskID) == [4812], sourceLocation: sourceLocation)
        let model = try await Self.loaded(on: router, sourceLocation: sourceLocation)
        return (router, queue, model)
    }

    /// The edge case "Shadow Decision": the queue's empty answer can come
    /// before or after the decision's own, and the workspace closes the
    /// review once both are in.
    @Test("approving the only review, then an empty queue, shows the empty detail", arguments: [false, true])
    func approvingTheLastReviewEmptiesTheWorkspace(queueEmptiesFirst: Bool) async throws {
        let (router, queue, model) = try await Self.onlyReview()

        if queueEmptiesFirst {
            try queue.empty()
            await router.reviews.load()
            #expect(router.closableDecidedReview == nil, "a review not yet decided was closable")
        }
        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.review.isDecided)
        if !queueEmptiesFirst {
            #expect(router.closableDecidedReview == nil, "the decided review was closable while the queue still held it")
            try queue.empty()
            await router.reviews.load()
        }
        try #require(router.reviews.state == .empty)
        #expect(router.closableDecidedReview == 4812)

        router.closeDecidedReviewIfQueueEmpty()

        #expect(router.paths[.review].contains(.review(4812)) == false)
        #expect(router.paths[.review].isEmpty)
        #expect(router.reviewDetail == .empty)
        #expect(router.closableDecidedReview == nil)
        #expect(router.screenModels.count == 0)
    }

    @Test("requesting changes on the only review, then an empty queue, shows the empty detail")
    func requestingChangesOnTheLastReviewEmptiesTheWorkspace() async throws {
        let (router, queue, model) = try await Self.onlyReview()

        model.review.openRequestChanges()
        let sheet = try #require(model.review.changesSheet)
        sheet.text = "Move the member count query into Organizations."
        await sheet.send()
        try #require(model.review.changesRequested)
        try queue.empty()
        await router.reviews.load()
        try #require(router.reviews.state == .empty)

        router.closeDecidedReviewIfQueueEmpty()

        #expect(router.paths[.review].isEmpty)
        #expect(router.reviewDetail == .empty)
    }

    /// How the review 4812 is left before the queue empties: its kept model
    /// never loaded, or decided elsewhere (a 409 conflict), neither a
    /// decision made here.
    enum Undecided: CaseIterable {
        case loading
        case conflict
    }

    /// The edge case "Who Else Is Watching": a review decided on the web
    /// leaves the queue but keeps its conflict notice here.
    @Test("an empty queue does not close a review not decided here", arguments: Undecided.allCases)
    func emptyQueueKeepsAnUndecidedReview(_ undecided: Undecided) async throws {
        let queue = try ReviewQueueSwitch(holding: [4812])
        let router = Self.router(queue: queue)
        router.select(.review)
        router.selectReview(4812)
        let model = router.reviewWorkspaceModel(for: 4812)
        if undecided == .conflict {
            await model.load()
            model.review.show(DecisionFixtures.conflict(.alreadyDecided, status: .approved, by: "Sam Rivera"))
            try #require(model.review.conflict != nil)
        }
        try #require(model.review.isDecided == false)
        try queue.empty()
        await router.reviews.load()
        try #require(router.reviews.state == .empty)

        #expect(router.closableDecidedReview == nil)
        router.closeDecidedReviewIfQueueEmpty()

        #expect(router.paths[.review] == [.review(4812)])
        #expect(router.reviewDetail == .review(4812))
    }

    /// The edge case "Pull the Rug": a review that arrives in the queue's
    /// next answer after the close asks to be picked, not the decided one.
    @Test("a review arriving after the close asks for a pick")
    func newReviewAfterTheCloseAsksForAPick() async throws {
        let (router, queue, model) = try await Self.onlyReview()
        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.review.isDecided)
        try queue.empty()
        await router.reviews.load()
        router.closeDecidedReviewIfQueueEmpty()
        try #require(router.reviewDetail == .empty)

        try queue.hold([4818])
        await router.reviews.load()

        #expect(router.reviews.state == .rows)
        #expect(router.reviewColumns.selection == nil)
        #expect(router.reviewDetail == .pick)
    }

    @Test("a file screen over the decided review holds the close until it is popped")
    func fileOverTheReviewHoldsTheClose() async throws {
        let (router, queue, model) = try await Self.onlyReview()
        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.review.isDecided)
        let file = AppRoute.reviewFile(ReviewFileTarget(taskID: 4812, index: 0, filesVersion: "v1", files: []))
        router.push(file, on: .review)
        try queue.empty()
        await router.reviews.load()
        try #require(router.reviews.state == .empty)

        #expect(router.closableDecidedReview == nil)
        router.closeDecidedReviewIfQueueEmpty()
        #expect(router.paths[.review] == [.review(4812), file])
        #expect(router.reviewDetail == .review(4812))

        // The write the detail column's Back makes.
        router.reviewColumns.detailPath = []
        #expect(router.closableDecidedReview == 4812)
        router.closeDecidedReviewIfQueueEmpty()

        #expect(router.paths[.review].isEmpty)
        #expect(router.reviewDetail == .empty)
    }

    /// The edge case "Offline after the decision": the queue keeps its last
    /// answer, so nothing closes until it says it is empty.
    @Test("an offline queue keeps the decided review")
    func offlineQueueKeepsTheDecidedReview() async throws {
        let offline = OSAllocatedUnfairLock(initialState: false)
        let queue = try ReviewQueueSwitch(holding: [4812])
        let router = Self.router(
            FixtureAPI(
                isOffline: { offline.withLock { $0 } },
                answering: { id in queue.answer(id) }
            )
        )
        await router.reviews.load()
        let model = try await Self.loaded(on: router)
        await model.review.approve(web: StubWebAuthenticator(outcome: .allow))
        try #require(model.review.isDecided)

        offline.withLock { $0 = true }
        try queue.empty()
        await router.reviews.load()

        #expect(router.reviews.state == .rows)
        #expect(router.closableDecidedReview == nil)
        router.closeDecidedReviewIfQueueEmpty()
        #expect(router.reviewDetail == .review(4812))
    }

    @Test("a review picked replaces what was open")
    func pickReplaces() {
        let router = AppRouter(api: nil)
        router.push(.review(4812), on: .review)
        router.push(.reviewFile(ReviewFileTarget(taskID: 4812, index: 0, filesVersion: "v1", files: [])), on: .review)

        router.selectReview(4818)

        #expect(router.paths[.review] == [.review(4818)])
        #expect(router.reviewColumns.selection == 4818)
        #expect(router.reviewColumns.detailPath.isEmpty)
    }

    @Test("the review tab's stack reads as the workspace and writes back")
    func columnsReadAndWrite() {
        let file = AppRoute.reviewFile(ReviewFileTarget(taskID: 4812, index: 0, filesVersion: "v1", files: []))
        var columns = ReviewColumns(path: [.review(4812), file])

        #expect(columns.selection == 4812)
        #expect(columns.detailPath == [file])

        columns.detailPath = []
        #expect(columns.path == [.review(4812)])

        let none = ReviewColumns(path: [])
        #expect(none.selection == nil)
        #expect(none.path.isEmpty)

        let fileFirst = ReviewColumns(path: [file])
        #expect(fileFirst.selection == nil)
        #expect(fileFirst.detailPath == [file])
    }

    @Test("only the Review tab beside a sidebar is the workspace", arguments: AppTab.allCases)
    func onlyReviewShowsWorkspace(tab: AppTab) {
        #expect(ShellLayout.sidebar.showsReviewColumns(on: tab) == (tab == .review))
        #expect(ShellLayout.tabs.showsReviewColumns(on: tab) == false)
    }

    // MARK: - Files

    @Test("a file picked in the spec shows beside it in the same diff model")
    func pickingAFile() async throws {
        let model = try await Self.loaded(on: Self.router())
        let content = try #require(model.review.content)
        let diff = try #require(model.diff)
        let second = try #require(content.files.compactMap(content.fileTarget(for:)).dropFirst().first)

        await model.select(second)

        #expect(model.diff === diff, "a file of the same list made a new diff model")
        #expect(model.shownFileIndex == second.index)
        #expect(diff.state == .file)
    }

    @Test("a file of another list starts a new diff model")
    func fileOfAnotherList() async throws {
        let model = try await Self.loaded(on: Self.router())
        let diff = try #require(model.diff)
        let other = ReviewFileTarget(taskID: 4812, index: 1, filesVersion: "v2", files: diff.target.files)

        await model.select(other)

        #expect(model.diff !== diff)
        #expect(model.diff?.target == other)
    }

    @Test("a reload with the same files keeps the file picked")
    func reloadKeepsFile() async throws {
        let model = try await Self.loaded(on: Self.router())
        let content = try #require(model.review.content)
        let second = try #require(content.files.compactMap(content.fileTarget(for:)).dropFirst().first)
        await model.select(second)

        await model.showFirstFile()

        #expect(model.shownFileIndex == second.index, "a reload went back to the first file")
    }

    /// After a 409 the file takes the review's new list before the spec
    /// does: the spec marks it, and picks another, by path (W2817).
    @Test("after a 409 the spec marks and picks the file by its path")
    func filesMovedOnByAConflict() async throws {
        // The spec's list is older, and puts the same files at 4 and 5.
        let stale = try DecisionFixtures.reviewData { review in
            review["files_version"] = "v0"
            let files = review["files"] as? [[String: Any]] ?? []
            review["files"] = files.map { file in
                var file = file
                if let index = file["index"] as? Int { file["index"] = index + 4 }
                return file
            }
        }
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let conflict = try DiffFixtures.filesChangedData()
        let first: @Sendable (String) -> Bool = { operation in
            operation == Operations.GetMyReviewFile.id && calls.withLock { $0.count(where: { $0 == operation }) } == 1
        }
        let files = FixtureAPI(
            onSend: { operation, _ in calls.withLock { $0.append(operation) } },
            answering: { first($0) ? conflict : nil },
            status: { first($0) ? 409 : nil }
        )
        let review = ReviewModel(taskID: 4812, api: FixtureAPI(replacing: [Operations.GetMyReview.id: stale]).client)
        let model = ReviewWorkspaceModel(review: review) { DiffModel(target: $0, api: files.client) }

        await model.load()

        let diff = try #require(model.diff)
        try #require(diff.target.filesVersion == DiffFixtures.filesVersion, "the file did not take the new list")
        #expect(diff.target.index == 0)
        #expect(model.shownFileIndex == 4, "the spec marked the file by the new list's index")

        let content = try #require(model.review.content)
        let second = try #require(content.files.compactMap(content.fileTarget(for:)).dropFirst().first)
        try #require(second.index == 5)
        await model.select(second)

        #expect(model.diff === diff, "a file of the spec's list made a new diff model on its stale version")
        #expect(diff.target.index == 1)
        #expect(diff.state == .file)
        #expect(model.shownFileIndex == 5)

        await model.showFirstFile()
        #expect(model.diff === diff, "a reload of the same spec went back to the first file")
        // The 409, the file again on the new list, then the file picked.
        #expect(calls.withLock { $0.count(where: { $0 == Operations.GetMyReviewFile.id }) } == 3)
    }

    @Test("a new list from a reload starts again from its first file in a new diff model")
    func newListStartsAgain() async throws {
        let isNew = OSAllocatedUnfairLock(initialState: false)
        let fresh = try DecisionFixtures.reviewData { review in review["files_version"] = "v2" }
        let api = FixtureAPI(answering: { operation in
            operation == Operations.GetMyReview.id && isNew.withLock { $0 } ? fresh : nil
        })
        let model = try await Self.loaded(on: Self.router(api))
        let content = try #require(model.review.content)
        let second = try #require(content.files.compactMap(content.fileTarget(for:)).dropFirst().first)
        await model.select(second)
        let picked = try #require(model.diff)

        isNew.withLock { $0 = true }
        await model.review.load()
        try #require(model.filesVersion == "v2")
        await model.showFirstFile()

        let diff = try #require(model.diff)
        #expect(diff !== picked, "the new list kept the old list's diff model")
        #expect(diff.target == model.firstFile)
        #expect(diff.target.filesVersion == "v2")
        #expect(model.shownFileIndex == model.firstFile?.index)
    }

    /// A new list that arrives while a picked file loads keeps its own
    /// place: the old list must not be noted after the file answers (W2817).
    @Test("a new list that arrives while a picked file loads keeps its diff model")
    func newListWhileAFileLoads() async throws {
        let isNew = OSAllocatedUnfairLock(initialState: false)
        let fresh = try DecisionFixtures.reviewData { review in review["files_version"] = "v2" }
        let gate = RequestGate()
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let api = FixtureAPI(
            answering: { operation in
                operation == Operations.GetMyReview.id && isNew.withLock { $0 } ? fresh : nil
            },
            hold: { operation in
                guard operation == Operations.GetMyReviewFile.id else { return }
                let count = sent.withLock { count in
                    count += 1
                    return count
                }
                if count == 2 { await gate.wait() }
            }
        )
        let model = try await Self.loaded(on: Self.router(api))
        let content = try #require(model.review.content)
        let second = try #require(content.files.compactMap(content.fileTarget(for:)).dropFirst().first)

        let picking = Task { await model.select(second) }
        await gate.untilHeld()
        isNew.withLock { $0 = true }
        await model.review.load()
        try #require(model.filesVersion == "v2")
        await model.showFirstFile()
        let current = try #require(model.diff)
        gate.open()
        await picking.value

        await model.showFirstFile()
        #expect(model.diff === current, "a reload of the same new list started again after the old pick answered")
    }

    @Test("a file is found by its path in another list")
    func targetPath() {
        let target = ReviewFileTarget(taskID: 4812, index: 1, filesVersion: "v1", files: DiffFixtures.files)

        #expect(target.path == "mobile/ios/StrideTests/SignInViewModelTests.swift")
        #expect(target.index(of: "mobile/ios/Stride/SignIn/SignInView.swift") == 0)
        #expect(target.index(of: "mobile/ios/Stride/Assets.xcassets/Logo.png") == nil, "a file with no stored diff has an index")
        #expect(target.index(of: "gone.swift") == nil)
        #expect(target.index(of: nil) == nil)
        #expect(ReviewFileTarget(taskID: 4812, index: 9, filesVersion: "v1", files: DiffFixtures.files).path == nil)
    }

    @Test("the spec marks only the file shown")
    func fileIsShown() throws {
        let shown = try #require(DiffFixtures.files.first)
        let other = try #require(DiffFixtures.files.dropFirst().first)
        let noDiff = try #require(DiffFixtures.files.last)

        #expect(shown.isShown(at: 0))
        #expect(other.isShown(at: 0) == false)
        #expect(shown.isShown(at: nil) == false)
        #expect(noDiff.isShown(at: nil) == false, "a file with no stored diff is marked while none shows")
    }

    @Test("the queue marks only the review shown")
    func queueRowIsSelected() async throws {
        let router = Self.router()
        await router.reviews.load()
        let row = try #require(router.reviews.rows.first)
        let taskID = try #require(row.taskID)

        #expect(row.isSelected(by: taskID))
        #expect(row.isSelected(by: taskID + 1) == false)
        #expect(row.isSelected(by: nil) == false)
    }

    @Test("a review with no stored diff shows no file")
    func noStoredDiff() async throws {
        let data = try DecisionFixtures.reviewData { review in
            let files = review["files"] as? [[String: Any]] ?? []
            review["files"] = files.map { file in
                var file = file
                file["index"] = NSNull()
                return file
            }
        }
        let model = try await Self.loaded(on: Self.router(FixtureAPI(replacing: [Operations.GetMyReview.id: data])))
        let content = try #require(model.review.content)
        try #require(content.files.isEmpty == false, "the review lost its files, not only their diffs")

        #expect(model.firstFile == nil)
        #expect(model.diff == nil)
    }

    @Test("show(index:) moves to that file and loads it")
    func diffShowIndex() async throws {
        let model = DiffModel(
            target: ReviewFileTarget(taskID: 4812, index: 0, filesVersion: DiffFixtures.filesVersion, files: DiffFixtures.files),
            api: FixtureAPI().client
        )
        await model.load()

        await model.show(index: 1)
        #expect(model.target.index == 1)
        #expect(model.state == .file)

        // A file with no stored diff is not openable, so nothing moves.
        await model.show(index: 7)
        #expect(model.target.index == 1)
    }

    // MARK: - Spec

    @Test("a criterion's status reads from the API", arguments: [
        ("met", ReviewCriterionStatus.met, VerdictState.passed),
        ("not_met", .notMet, .failed),
        ("unknown", .notAssessed, .notAssessed),
    ])
    func criterionStatus(apiValue: String, status: ReviewCriterionStatus, verdict: VerdictState) {
        #expect(ReviewCriterionStatus(apiValue: apiValue) == status)
        #expect(status.verdict == verdict)
    }

    @Test("a criterion with no status is not assessed and says so")
    func criterionWithoutStatus() {
        let line = ReviewCriterionLine(text: "Approve still needs Face ID", status: ReviewCriterionStatus(apiValue: nil))

        #expect(line.status == .notAssessed)
        #expect(line.statusWord.resolved(in: Self.en) == "Not assessed")
        #expect(ReviewCriterionLine(text: "Met", status: .met).statusWord.resolved(in: Self.en) == "Met")
        #expect(ReviewCriterionLine(text: "Not met", status: .notMet).statusWord.resolved(in: Self.en) == "Not met")
    }

    @Test("a criterion with no text draws no blank line, and still counts")
    func criterionWithoutText() async throws {
        let data = try DecisionFixtures.reviewData { review in
            let criteria = review["acceptance_criteria"] as? [[String: Any]] ?? []
            review["acceptance_criteria"] = criteria + [
                ["criterion": NSNull(), "status": "met"],
                ["criterion": " \u{3000}\n", "status": "met"],
            ]
        }
        let model = try await Self.loaded(on: Self.router(FixtureAPI(replacing: [Operations.GetMyReview.id: data])))
        let content = try #require(model.review.content)

        #expect(content.criteria.count == 2, "a criterion with no text has a line")
        #expect(content.criteria.allSatisfy { $0.text.isEmpty == false })
        #expect(content.criteriaCount?.count == 4)
    }

    @Test("a review with no criteria keeps the phone's sections")
    func noCriteria() async throws {
        let data = try DecisionFixtures.reviewData { review in review["acceptance_criteria"] = [[String: Any]]() }
        let model = try await Self.loaded(on: Self.router(FixtureAPI(replacing: [Operations.GetMyReview.id: data])))
        let content = try #require(model.review.content)

        #expect(content.specSections == content.sections)
        #expect(content.specSections.contains(.criteria) == false)
    }

    @Test("criteria come first when there is no summary")
    func criteriaFirstWithoutSummary() async throws {
        let data = try DecisionFixtures.reviewData { review in review["summary"] = NSNull() }
        let model = try await Self.loaded(on: Self.router(FixtureAPI(replacing: [Operations.GetMyReview.id: data])))
        let content = try #require(model.review.content)

        #expect(content.specSections.first == .criteria)
    }

    // MARK: - Layout

    @Test("the layout follows the column's width and the text size", arguments: [
        (Double(820), false, ReviewWorkspaceLayout.sideBySide),
        (599, false, .sideBySide),
        (560, false, .sideBySide),
        (559, false, .stacked),
        (820, true, .stacked),
    ])
    func layout(width: Double, isAccessibilitySize: Bool, expected: ReviewWorkspaceLayout) {
        #expect(ReviewWorkspaceLayout(width: width, isAccessibilitySize: isAccessibilitySize) == expected)
    }

    @Test("the spec takes 0.85 parts of the two columns")
    func specWidth() {
        #expect(ReviewWorkspaceLayout.specWidth(in: 864) == 340)
        #expect(ReviewWorkspaceLayout.specWidth(in: 10) == 0)
    }

    @Test(
        "the verdict tiles go one to a row only in a spec narrower than two tiles",
        arguments: [
            (ReviewWorkspaceLayout.sideBySide, Double(599), true),
            // The iPhone Duo's inner display beside the queue, whose spec
            // rows stack their paths too (D490).
            (.sideBySide, 666, true),
            (.sideBySide, 816, true),
            (.sideBySide, 817, false),
            (.sideBySide, 864, false),
            (.stacked, 599, false),
        ]
    )
    func tilesInOneColumn(layout: ReviewWorkspaceLayout, width: Double, expected: Bool) {
        #expect(layout.tilesInOneColumn(in: width) == expected)
    }

    @Test("the buttons stack at the accessibility sizes")
    func barPlacement() {
        #expect(ReviewBarPlacement(workspaceAt: false) == .header)
        #expect(ReviewBarPlacement(workspaceAt: true) == .stacked)
        #expect(ReviewBarPlacement.header.isSideBySide)
        #expect(ReviewBarPlacement.header.identifier == "review-workspace-actions")
        #expect(ReviewBarPlacement.stacked.identifier == "review-bottom-bar")
        #expect(ReviewBarPlacement.stacked.followsSpec)
        #expect(ReviewBarPlacement.header.followsSpec == false)
        #expect(ReviewBarPlacement.pinned.isPinned)
        #expect(ReviewBarPlacement.header.isPinned == false)
        #expect(ReviewBarPlacement.stacked.isPinned == false)
    }

    @Test("a picked row's content clears the selection bar")
    func selectionBarInset() {
        #expect(SelectionBar.contentInset(isSelected: true) == 10)
        #expect(SelectionBar.contentInset(isSelected: false) == 0)
    }

    @Test("the phone's buttons are pinned, and stacked at the accessibility sizes")
    func phoneBarPlacement() {
        #expect(ReviewBarPlacement(phoneAt: false) == .pinned)
        #expect(ReviewBarPlacement(phoneAt: true) == .stacked)
        #expect(ReviewBarPlacement.pinned.noticeInset == 12)
        #expect(ReviewBarPlacement.stacked.noticeInset == 0)
        #expect(ReviewBarPlacement.pinned.noticeMaxWidth == 640)
        #expect(ReviewBarPlacement.stacked.noticeMaxWidth == .infinity)
    }

    @Test("the verdict tiles go one to a row in a narrow column or at the accessibility sizes", arguments: [
        (false, false, false),
        (true, false, true),
        (false, true, true),
        (true, true, true),
    ])
    func verdictTilesInOneColumn(narrowColumn: Bool, isAccessibilitySize: Bool, expected: Bool) {
        #expect(ReviewVerdictsSection.tilesInOneColumn(narrowColumn: narrowColumn, isAccessibilitySize: isAccessibilitySize) == expected)
    }

    @Test("a file row puts its path on its own line in a narrow column or at the accessibility sizes", arguments: [
        (false, false, false),
        (true, false, true),
        (false, true, true),
        (true, true, true),
    ])
    func filePathOnItsOwnLine(narrowColumn: Bool, isAccessibilitySize: Bool, expected: Bool) {
        #expect(ReviewFileRowView.pathOnItsOwnLine(narrowColumn: narrowColumn, isAccessibilitySize: isAccessibilitySize) == expected)
    }

    @Test("only a floating toast casts a shadow")
    func toastShadow() {
        #expect(DecisionToastShadow.opacity(floats: true) > 0)
        #expect(DecisionToastShadow.opacity(floats: false) == 0)
    }

    @Test("the queue column is narrower than the Agents list")
    func queueWidth() {
        let queue = SplitColumnWidth.reviewQueue
        let agents = SplitColumnWidth.status

        #expect(queue.min < agents.min)
        #expect(queue.ideal < agents.ideal)
        #expect(queue.max < agents.max)
    }

    // MARK: - Stub

    @Test("the workspace stub reads its state", arguments: [
        (["-StrideStubReviewWorkspace", "large"], StubReviewWorkspace.large as StubReviewWorkspace?),
        (["-StrideStubReviewWorkspace", "empty"], .empty),
        (["-StrideStubReviewWorkspace", "last"], .last),
        (["-StrideStubReviewWorkspace", "other"], nil),
        (["-StrideStubReviewWorkspace"], nil),
        ([String](), nil),
    ])
    func stub(arguments: [String], expected: StubReviewWorkspace?) {
        #expect(StubReviewWorkspace(arguments: arguments) == expected)
    }

    @Test("the large stub answers a review a tablet may approve")
    func largeStub() async throws {
        let replacements = StubReviewWorkspace.replacements(arguments: ["-StrideStubReviewWorkspace", "large"])
        let model = try await Self.loaded(on: Self.router(FixtureAPI(replacing: replacements)))

        #expect(model.review.content?.files.count == 14)
        #expect(model.review.approvableHere)
    }

    @Test("the last stub's queue holds one review until a decision on it", arguments: [
        Operations.ApproveMyReview.id,
        Operations.RequestMyReviewChanges.id,
    ])
    func lastStub(decision: String) throws {
        #expect(StubReviewWorkspace.lastReviewQueue(arguments: ["-StrideStubReviewWorkspace", "large"]) == nil)
        let queue = try #require(StubReviewWorkspace.lastReviewQueue(arguments: ["-StrideStubReviewWorkspace", "last"]))
        #expect(queue.answer(Operations.GetMyReview.id) == nil)
        #expect(try Self.queued(in: queue) == [4812])

        queue.receive(Operations.GetMyReview.id)
        queue.receive(Operations.CreateMyReviewApprovalChallenge.id)
        #expect(try Self.queued(in: queue) == [4812])

        queue.receive(decision)
        #expect(try Self.queued(in: queue).isEmpty)
    }

    /// The task ids of the reviews `queue` answers the queue with.
    private static func queued(
        in queue: StubLastReviewQueue,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [Int] {
        let body = try #require(queue.answer(Operations.ListMyReviews.id), sourceLocation: sourceLocation)
        let root = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any], sourceLocation: sourceLocation)
        let reviews = try #require(root["data"] as? [[String: Any]], sourceLocation: sourceLocation)
        return reviews.compactMap { $0["task_id"] as? Int }
    }
}
