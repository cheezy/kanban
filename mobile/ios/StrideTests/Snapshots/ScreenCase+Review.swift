import Foundation
import SwiftUI

@testable import Stride
@testable import StrideKit

/// A review, a changed file and the iPad's review workspace.
extension ScreenCase {
    static let review: [ScreenCase] = [
        ScreenCase("Review", "review", pad: .column(640), inGerman: true) {
            await reviewScreen(ScreenFixtures.api) { $0.state == .review }
        },
        ScreenCase("Review", "loading", hasText: false) {
            await reviewScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Review", "nothing saved") {
            await reviewScreen(ScreenFixtures.unreachable(Operations.GetMyReview.id)) { $0.state == .nothingSaved }
        },
        // What a review shows while the device is offline: the saved copy
        // under the banner. Coming back to a review that went is the
        // "unavailable" case, and `ReviewConnectivityTests` tests the turn.
        ScreenCase("Review", "offline with the saved copy") {
            let container = try TemporaryContainer()
            let cache = Cache(container: container.url)
            await ReviewModel(taskID: 4812, api: ScreenFixtures.api, cache: cache, connectivity: ScreenFixtures.online)
                .load()
            let offline = ScreenFixtures.unreachable(Operations.GetMyReview.id)

            return await reviewScreen(offline, cache: cache, retaining: [container]) {
                $0.state == .review && $0.offlineBanner != nil && $0.canAct == false
            }
        },
        // Back from the background or a screen that covered it: the buttons
        // are off, with no banner, until the review is read again.
        ScreenCase("Review", "waiting to be read again") {
            await reviewScreen(ScreenFixtures.api, goesToTheBack: true) {
                $0.state == .review && $0.canAct == false && $0.offlineBanner == nil
            }
        },
        ScreenCase("Review", "unavailable") {
            await reviewScreen(ScreenFixtures.gone(Operations.GetMyReview.id)) { $0.state == .unavailable }
        },
        ScreenCase("Review", "too large for a phone", pad: .column(640)) {
            await reviewScreen(ScreenFixtures.replacing(try FixtureAPI.largeReview)) {
                $0.state == .review && $0.largeChange != nil
            }
        },
        ScreenCase("Review", "renames too large for a phone", pad: .column(640), inGerman: true) {
            let renames = try DecisionFixtures.renamesReview()
            return await reviewScreen(ScreenFixtures.replacing([Operations.GetMyReview.id: renames])) {
                $0.state == .review && $0.largeChange?.changedLines == 0
            }
        },
        ScreenCase("Review", "already decided") {
            await reviewScreen(ScreenFixtures.api, deciding: conflict(.alreadyDecided)) { model in
                guard case .alreadyDecided = model.conflict else { return false }

                return model.state == .review
            }
        },
        ScreenCase("Review", "resubmitted") {
            await reviewScreen(ScreenFixtures.api, deciding: conflict(.resubmitted)) {
                $0.state == .review && $0.conflict == .resubmitted
            }
        },
    ]

    static let diff: [ScreenCase] = [
        ScreenCase("Diff", "file", pad: .column(640), inGerman: true) {
            await diffScreen(ScreenFixtures.api) { $0.state == .file }
        },
        ScreenCase("Diff", "loading", hasText: false) {
            await diffScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Diff", "nothing saved") {
            let offline = ScreenFixtures.unreachable(Operations.GetMyReviewFile.id, Operations.GetMyReview.id)
            return await diffScreen(offline) { $0.state == .nothingSaved }
        },
        ScreenCase("Diff", "gone") {
            await diffScreen(ScreenFixtures.gone(Operations.GetMyReviewFile.id, error: "not_found")) { $0.state == .gone }
        },
    ]

    /// The review workspace, which only an iPad's regular width shows.
    static let workspace: [ScreenCase] = [
        ScreenCase("Review workspace", "review and file", pad: .fills) {
            await workspaceScreen(ScreenFixtures.api) { $0.state == .review && $1.diff?.state == .file }
        },
        ScreenCase("Review workspace", "a large change a tablet may approve", pad: .fills) {
            await workspaceScreen(ScreenFixtures.replacing(try FixtureAPI.largeReviewOnTablet)) {
                $0.state == .review && $0.approvableHere && $1.diff?.state == .file
            }
        },
        // The placeholder keeps to the readable column until the review is in.
        ScreenCase("Review workspace", "loading", hasText: false, pad: .column(640)) {
            await workspaceScreen(ScreenFixtures.held(), loads: false) { review, _ in review.state == .loading }
        },
    ]

    /// The server's answer to a decision on a review that changed first:
    /// someone else approved it, or the agent sent it for review again.
    private static func conflict(
        _ error: Components.Schemas.ReviewConflict._ErrorPayload.Value1Payload
    ) -> Components.Schemas.ReviewConflict {
        let decided = error == .alreadyDecided

        return DecisionFixtures.conflict(
            error,
            status: decided ? .approved : nil,
            by: decided ? "Sam Rivera" : nil,
            message: "This review has changed."
        )
    }

    @MainActor
    private static func reviewScreen(
        _ api: any StrideAPI,
        cache: Cache? = nil,
        retaining retained: [Any] = [],
        loads: Bool = true,
        goesToTheBack: Bool = false,
        deciding conflict: Components.Schemas.ReviewConflict? = nil,
        holds: @escaping @MainActor (ReviewModel) -> Bool
    ) async -> ScreenSubject {
        let model = ReviewModel(taskID: 4812, api: api, cache: cache, connectivity: ScreenFixtures.online)
        if loads { await model.load() }
        if goesToTheBack { model.wentToTheBack() }
        if let conflict { model.show(conflict) }

        return ScreenSubject(ReviewView(model: model), retaining: retained) { holds(model) }
    }

    @MainActor
    private static func diffScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        holds: @escaping @MainActor (DiffModel) -> Bool
    ) async -> ScreenSubject {
        let model = DiffModel(target: DiffFixtures.target(index: 0), api: api, connectivity: ScreenFixtures.online)
        if loads { await model.load() }

        return ScreenSubject(DiffView(model: model)) { holds(model) }
    }

    @MainActor
    private static func workspaceScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        holds: @escaping @MainActor (ReviewModel, ReviewWorkspaceModel) -> Bool
    ) async -> ScreenSubject {
        let review = ReviewModel(taskID: 4812, api: api, connectivity: ScreenFixtures.online)
        let model = ReviewWorkspaceModel(review: review) { target in
            DiffModel(target: target, api: api, connectivity: ScreenFixtures.online)
        }
        if loads { await model.load() }

        return ScreenSubject(ReviewWorkspaceView(model: model) {}) { holds(review, model) }
    }
}
