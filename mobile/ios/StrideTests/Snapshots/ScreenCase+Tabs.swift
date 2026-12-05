import Foundation
import SwiftUI

@testable import Stride
@testable import StrideKit

/// The Now and Review tabs' first screens.
extension ScreenCase {
    static let now: [ScreenCase] = [
        ScreenCase("Now", "cards", pad: .column(640), inGerman: true) {
            await nowScreen(ScreenFixtures.api) { $0.state == .cards }
        },
        ScreenCase("Now", "loading") {
            await nowScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Now", "empty") {
            let nothing = #"{"data": {"items": [], "summary": {"waiting": 0, "held_up": 0, "agents_working": 0}}}"#
            return await nowScreen(ScreenFixtures.answering(Operations.ListMyDecisions.id, nothing)) { $0.state == .empty }
        },
        ScreenCase("Now", "nothing saved") {
            await nowScreen(ScreenFixtures.unreachable(Operations.ListMyDecisions.id)) { $0.state == .nothingSaved }
        },
        ScreenCase("Now", "offline with the saved list") {
            let container = try TemporaryContainer()
            let cache = Cache(container: container.url)
            await NowModel(api: ScreenFixtures.api, cache: cache, connectivity: ScreenFixtures.online).load()
            let offline = ScreenFixtures.unreachable(Operations.ListMyDecisions.id)

            return await nowScreen(offline, cache: cache, retaining: [container]) {
                $0.state == .cards && $0.offlineBanner != nil
            }
        },
    ]

    static let reviewQueue: [ScreenCase] = [
        ScreenCase("Review queue", "rows", pad: .column(640), inGerman: true) {
            await queueScreen(ScreenFixtures.api) { $0.state == .rows }
        },
        ScreenCase("Review queue", "loading") {
            await queueScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Review queue", "empty") {
            await queueScreen(ScreenFixtures.replacing(FixtureAPI.emptyReviewQueue)) { $0.state == .empty }
        },
        ScreenCase("Review queue", "nothing saved") {
            await queueScreen(ScreenFixtures.unreachable(Operations.ListMyReviews.id)) { $0.state == .nothingSaved }
        },
    ]

    @MainActor
    private static func nowScreen(
        _ api: any StrideAPI,
        cache: Cache? = nil,
        retaining retained: [Any] = [],
        loads: Bool = true,
        holds: @escaping @MainActor (NowModel) -> Bool
    ) async -> ScreenSubject {
        let router = AppRouter(api: api, cache: cache, connectivity: ScreenFixtures.online)
        if loads { await router.now.load() }
        let view = NowView(model: router.now, actions: router.nowActions, router: router, showsCornerButtons: true)

        return ScreenSubject(view, retaining: retained) { holds(router.now) }
    }

    @MainActor
    private static func queueScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        holds: @escaping @MainActor (ReviewQueueModel) -> Bool
    ) async -> ScreenSubject {
        let model = ReviewQueueModel(api: api, connectivity: ScreenFixtures.online)
        if loads { await model.load() }

        return ScreenSubject(ReviewQueueView(model: model)) { holds(model) }
    }
}
