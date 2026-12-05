import Foundation
import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// The sheets over the tabs: New task, a Now card's Reply and View attempt,
/// and a review's Request changes.
extension ScreenCase {
    static let capture: [ScreenCase] = [
        ScreenCase("New task", "boards", background: .surface, pad: .column(640), inGerman: true) {
            let boards = ScreenFixtures.replacing(try FixtureAPI.boardsAcrossWorkspaces)
            return await captureScreen(boards) { $0.selectedBoardName != nil }
        },
        ScreenCase("New task", "loading", background: .surface) {
            await captureScreen(ScreenFixtures.held(), loads: false) { $0.hasAnswer == false && $0.loadProblem == nil }
        },
        ScreenCase("New task", "unreachable", background: .surface) {
            await captureScreen(ScreenFixtures.unreachable(Operations.ListMyBoards.id)) { $0.loadProblem == .unreachable }
        },
        ScreenCase("New task", "no boards", background: .surface) {
            await captureScreen(ScreenFixtures.answering(Operations.ListMyBoards.id, #"{"data": []}"#)) { $0.hasNoBoards }
        },
        ScreenCase("New task", "nothing saved", background: .surface) {
            await captureScreen(ScreenFixtures.unreachable(Operations.ListMyBoards.id), offline: true) {
                $0.loadProblem == .nothingSaved
            }
        },
    ]

    static let reply: [ScreenCase] = [
        ScreenCase("Reply", "empty", pad: .column(640), inGerman: true) {
            let reply = ReplyModel.sample

            return ScreenSubject(ReplySheet(reply: reply, send: {})) { reply.text.isEmpty && reply.problem == nil }
        },
    ]

    static let attempt: [ScreenCase] = [
        ScreenCase("View attempt", "attempt", pad: .column(640), inGerman: true) {
            await attemptScreen(ScreenFixtures.api) {
                if case .loaded = $0.state { true } else { false }
            }
        },
        ScreenCase("View attempt", "loading") {
            await attemptScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("View attempt", "unavailable") {
            await attemptScreen(ScreenFixtures.unreachable(Operations.GetMyGoalAfterGoal.id)) { $0.state == .unavailable }
        },
    ]

    static let requestChanges: [ScreenCase] = [
        ScreenCase("Request changes", "empty", background: .surface, pad: .column(640), inGerman: true) {
            let model = RequestChangesModel.sample

            return ScreenSubject(RequestChangesSheet(model: model)) { model.text.isEmpty && model.problem == nil }
        },
    ]

    /// The New task sheet. An offline device says so only through the
    /// model's own watch, so an offline sheet waits for it.
    @MainActor
    private static func captureScreen(
        _ api: any StrideAPI,
        offline: Bool = false,
        loads: Bool = true,
        holds: @escaping @MainActor (CaptureModel) -> Bool
    ) async -> ScreenSubject {
        let connectivity = offline ? Connectivity.offline : ScreenFixtures.online
        let model = CaptureModel(api: api, connectivity: connectivity)
        if loads { await model.load() }
        if offline {
            let watching = Task { await model.observe() }
            await waitUntil { model.isOnline == false }
            watching.cancel()
        }

        return ScreenSubject(CaptureView(model: model)) { holds(model) }
    }

    @MainActor
    private static func attemptScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        holds: @escaping @MainActor (HookAttemptModel) -> Bool
    ) async -> ScreenSubject {
        let model = HookAttemptModel(cardID: "hook-4815", goalID: 4790, identifier: "G88", api: api)
        if loads { await model.load() }

        return ScreenSubject(HookAttemptView(attempt: model)) { holds(model) }
    }
}
