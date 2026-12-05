import Foundation
import SwiftUI

@testable import Stride
@testable import StrideKit

/// The screens a target, a goal and a task open.
extension ScreenCase {
    /// A viewer's target is not a case: the screen draws the same for a
    /// read-only viewer as for the owner, who edits it on the web.
    static let target: [ScreenCase] = [
        ScreenCase("Target", "target", pad: .column(640), inGerman: true) {
            await targetScreen(ScreenFixtures.api) { $0.state == .target }
        },
        ScreenCase("Target", "loading", hasText: false) {
            await targetScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Target", "nothing saved") {
            await targetScreen(ScreenFixtures.unreachable(Operations.GetMyTarget.id)) { $0.state == .nothingSaved }
        },
        ScreenCase("Target", "not found") {
            await targetScreen(ScreenFixtures.gone(Operations.GetMyTarget.id)) { $0.state == .notFound }
        },
        ScreenCase("Target", "no goals") {
            await targetScreen(ScreenFixtures.replacing(try FixtureAPI.targetWithNoGoals)) { $0.state == .target }
        },
        ScreenCase("Target", "archived") {
            await targetScreen(ScreenFixtures.replacing(try FixtureAPI.targetArchived)) { $0.state == .target }
        },
        ScreenCase("Target", "slipped only") {
            await targetScreen(ScreenFixtures.replacing(try FixtureAPI.targetSlippedOnly)) { $0.state == .target }
        },
    ]

    static let goal: [ScreenCase] = [
        ScreenCase("Goal", "goal", pad: .column(640), inGerman: true) {
            await goalScreen(ScreenFixtures.replacing(try FixtureAPI.goalWithEveryColumn)) { $0.state == .goal }
        },
        ScreenCase("Goal", "loading", hasText: false) {
            await goalScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Goal", "nothing saved") {
            await goalScreen(ScreenFixtures.unreachable(Operations.GetMyGoal.id)) { $0.state == .nothingSaved }
        },
        ScreenCase("Goal", "gone") {
            await goalScreen(ScreenFixtures.gone(Operations.GetMyGoal.id)) { $0.state == .gone }
        },
        ScreenCase("Goal", "no tasks") {
            await goalScreen(ScreenFixtures.replacing(try FixtureAPI.goalWithNoTasks)) { $0.state == .goal }
        },
    ]

    static let task: [ScreenCase] = [
        ScreenCase("Task", "task", pad: .column(640), inGerman: true) {
            await taskScreen(ScreenFixtures.api) { $0.state == .task }
        },
        ScreenCase("Task", "loading", hasText: false) {
            await taskScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Task", "nothing saved") {
            await taskScreen(ScreenFixtures.unreachable(Operations.GetMyTask.id)) { $0.state == .nothingSaved }
        },
        ScreenCase("Task", "gone") {
            await taskScreen(ScreenFixtures.gone(Operations.GetMyTask.id)) { $0.state == .gone }
        },
        ScreenCase("Task", "archived") {
            await taskScreen(ScreenFixtures.replacing(try FixtureAPI.archivedTask)) { $0.state == .task }
        },
        ScreenCase("Task", "bare") {
            await taskScreen(ScreenFixtures.replacing(try FixtureAPI.bareTask)) { $0.state == .task }
        },
        ScreenCase("Task", "already decided") {
            await taskScreen(ScreenFixtures.api, alreadyDecided: true) { $0.state == .task }
        },
    ]

    @MainActor
    private static func targetScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        holds: @escaping @MainActor (TargetModel) -> Bool
    ) async -> ScreenSubject {
        let model = TargetModel(targetID: 3, api: api, connectivity: ScreenFixtures.online)
        if loads { await model.load() }

        return ScreenSubject(TargetView(model: model, showGoals: {})) { holds(model) }
    }

    @MainActor
    private static func goalScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        holds: @escaping @MainActor (GoalModel) -> Bool
    ) async -> ScreenSubject {
        let model = GoalModel(goalID: 4790, api: api, connectivity: ScreenFixtures.online)
        if loads { await model.load() }

        return ScreenSubject(GoalView(model: model, open: { _ in }, showGoals: {})) { holds(model) }
    }

    @MainActor
    private static func taskScreen(
        _ api: any StrideAPI,
        loads: Bool = true,
        alreadyDecided: Bool = false,
        holds: @escaping @MainActor (TaskDetailModel) -> Bool
    ) async -> ScreenSubject {
        let target = TaskTarget(taskID: 4812, boardID: 55, alreadyDecided: alreadyDecided)
        let model = TaskDetailModel(target: target, api: api, connectivity: ScreenFixtures.online)
        if loads { await model.load() }

        return ScreenSubject(TaskDetailView(model: model)) { holds(model) }
    }
}
