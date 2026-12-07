import Foundation
import os
import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// Picking a goal on the Boards tab's Backlog to move all of its Backlog
/// tasks to Ready (W3034): the goal goes to the server as one id in
/// `goal_ids`, none of its tasks goes in `task_ids` as well, and a picked
/// goal counts once against the limit.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GoalPromoteTests {
    private nonisolated static let goalID = FixtureAPI.boardGoalID

    // MARK: Fixtures

    /// The column's goal G88, as the model shows it.
    private static func goal(
        of model: BoardsModel,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> BoardGoalContent {
        try #require(model.grouped.sections.compactMap(\.goal).first, sourceLocation: sourceLocation)
    }

    // MARK: Sending

    @Test("BoardPromotion sends a picked goal in goal_ids")
    func sendsGoalIDs() async throws {
        let sent = HeardRequests()
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(sent: sent))
        let goal = try Self.goal(of: model)
        #expect(model.canToggle(goal))

        model.toggle(goal)
        model.promotion.toggle(4901)
        #expect(model.promotion.isGoalSelected(Self.goalID))
        #expect(model.promotion.count == 2)
        #expect(model.canMove)

        await model.promote()

        let promotes = try sent.promotes()
        try #require(promotes.count == 1)
        let heard = try #require(promotes.first)
        #expect(heard.ids == [4901])
        #expect(heard.goalIDs == [Self.goalID])
        #expect(model.promotion.isEmpty)
    }

    @Test("BoardPromotion does not send a task under a picked goal in task_ids")
    func goalTasksNotSentAlone() async throws {
        let sent = HeardRequests()
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(sent: sent))
        let goal = try Self.goal(of: model)
        let task = try #require(model.cards.first { $0.id == 4902 })
        model.promotion.toggle(4902, goal: Self.goalID)
        model.promotion.toggle(4903, goal: Self.goalID)
        #expect(model.promotion.selected == [4902, 4903])

        // Picking the goal lets go of its tasks picked on their own, and they
        // cannot be picked alone while it is.
        model.toggle(goal)
        #expect(model.promotion.selected.isEmpty)
        #expect(model.promotion.goals == [Self.goalID])
        #expect(model.promotion.isPicked(4902, goal: Self.goalID))
        #expect(model.canToggle(task) == false)
        model.promotion.toggle(4902, goal: Self.goalID)
        #expect(model.promotion.selected.isEmpty)
        #expect(model.promotion.count == 1)

        await model.promote()

        let promotes = try sent.promotes()
        try #require(promotes.count == 1)
        let heard = try #require(promotes.first)
        #expect(heard.ids == nil)
        #expect(heard.goalIDs == [Self.goalID])
    }

    @Test("putting a goal back leaves its tasks unpicked and free to pick")
    func goalPutBack() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api())
        let goal = try Self.goal(of: model)
        let task = try #require(model.cards.first { $0.id == 4902 })

        model.toggle(goal)
        model.toggle(goal)

        #expect(model.promotion.isEmpty)
        #expect(model.promotion.isPicked(4902, goal: Self.goalID) == false)
        #expect(model.canToggle(task))
    }

    @Test("BoardPromotion with nothing picked sends nothing")
    func nothingPicked() async throws {
        let sent = HeardRequests()
        let promotion = BoardPromotion()
        let api = try PromoteFixtures.api(sent: sent)

        let shown = await promotion.promote(shown: [4901], shownGoals: [Self.goalID], boardID: 13, using: api.client)

        #expect(shown == false)
        #expect(sent.count(of: PromoteFixtures.promoteID) == 0)
        #expect(promotion.notice == nil)
    }

    @Test("BoardPromotion decodes the goal promote fixture into moved count")
    func decodesGoalFixture() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(replacing: try FixtureAPI.goalPromoted))
        model.toggle(try Self.goal(of: model))

        await model.promote()

        #expect(model.promotion.notice == .moved(count: 2, alreadyReady: 0))
        #expect(model.promotion.isEmpty)
    }

    // MARK: The limit

    @Test("BoardPromotion counts goals and tasks together against the limit")
    func limitCountsGoalsAndTasks() {
        let promotion = BoardPromotion()
        for id in 1...(BoardPromotion.limit - 1) { promotion.toggle(id) }
        #expect(promotion.canToggleGoal(Self.goalID, tasks: []))

        promotion.toggleGoal(Self.goalID, tasks: [])
        #expect(promotion.count == BoardPromotion.limit)

        // Full: neither another card nor another goal fits.
        #expect(promotion.canToggle(5000) == false)
        #expect(promotion.canToggleGoal(4791, tasks: []) == false)
        promotion.toggleGoal(4791, tasks: [])
        #expect(promotion.isGoalSelected(4791) == false)
        // The picked goal can still go back.
        #expect(promotion.canToggleGoal(Self.goalID, tasks: []))
    }

    @Test("a goal fits a full selection when picking it lets go of its own picked tasks")
    func goalTakesItsTasksRoom() {
        let promotion = BoardPromotion()
        for id in 1...BoardPromotion.limit { promotion.toggle(id) }
        #expect(promotion.count == BoardPromotion.limit)

        // Two of the picked cards are the goal's: picking it frees their room.
        #expect(promotion.canToggleGoal(Self.goalID, tasks: [1, 2]))
        promotion.toggleGoal(Self.goalID, tasks: [1, 2])

        #expect(promotion.count == BoardPromotion.limit - 1)
        #expect(promotion.isSelected(1) == false)

        // Full again: a goal with none of its tasks picked does not fit, and
        // one with a single picked task fits, since that task's room is the
        // goal's.
        promotion.toggle(5000)
        #expect(promotion.count == BoardPromotion.limit)
        #expect(promotion.canToggleGoal(4791, tasks: []) == false)
        #expect(promotion.canToggleGoal(4791, tasks: [3]))
    }

    // MARK: Refusals

    @Test("BoardPromotion keeps the picked goal after a WIP refusal")
    func wipRefusalKeepsGoal() async throws {
        let refusal = #"{"error": "wip_limit_reached", "message": "Ready is full."}"#
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(answeringPath: PromoteFixtures.answeringPromote(422, refusal)))
        model.toggle(try Self.goal(of: model))
        model.promotion.toggle(4901)
        model.promotion.needsReview = true

        await model.promote()

        #expect(model.promotion.notice == .full)
        #expect(model.promotion.goals == [Self.goalID])
        #expect(model.promotion.selected == [4901])
        #expect(model.promotion.needsReview)
        #expect(model.canMove)
    }

    @Test(
        "a not_promotable refusal that names no task counts the tasks sent, never a goal",
        arguments: [(withTask: true, notice: PromoteNotice.notPromotable(count: 1)), (withTask: false, notice: .gone)]
    )
    func namelessRefusalCountsTasksOnly(withTask: Bool, notice: PromoteNotice) async throws {
        let refusal = #"{"error": "not_promotable", "message": "No."}"#
        let model = await PromoteFixtures.loaded(
            try PromoteFixtures.api(answeringPath: PromoteFixtures.answeringPromote(422, refusal))
        )
        model.toggle(try Self.goal(of: model))
        if withTask { model.promotion.toggle(4901) }

        await model.promote()

        #expect(model.promotion.notice == notice)
        #expect(model.promotion.goals == [Self.goalID])
    }

    @Test("a goal that comes to more than 100 tasks moves nothing and keeps its pick")
    func goalTooLarge() async throws {
        let refusal = #"{"errors": {"goal_ids": ["come to more than 100 tasks"]}}"#
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(answeringPath: PromoteFixtures.answeringPromote(422, refusal)))
        model.toggle(try Self.goal(of: model))

        await model.promote()

        #expect(model.promotion.notice == .goalTooLarge)
        #expect(model.promotion.notice?.isProblem == true)
        #expect(model.promotion.goals == [Self.goalID])
    }

    @Test("a refusal to someone who may not change the board keeps the picked goal")
    func forbiddenKeepsGoal() async throws {
        let refusal = #"{"error": "Forbidden", "message": "This needs write access."}"#
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(answeringPath: PromoteFixtures.answeringPromote(403, refusal)))
        model.toggle(try Self.goal(of: model))

        await model.promote()

        #expect(model.promotion.notice == .forbidden)
        #expect(model.promotion.goals == [Self.goalID])
    }

    @Test("a goal archived before the promote is gone, and the reload lets go of it")
    func archivedGoalDropped() async throws {
        let promoted = OSAllocatedUnfairLock(initialState: false)
        let without = try #require(try FixtureAPI.boardColumnWithoutGoal[Operations.GetMyBoardColumn.id])
        let sent = HeardRequests()
        let api = FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            onSend: { operation, body in
                sent.hear(operation, body)
                if operation == PromoteFixtures.promoteID { promoted.withLock { $0 = true } }
            },
            answering: { operation in
                operation == Operations.GetMyBoardColumn.id && promoted.withLock({ $0 }) ? without : nil
            },
            answeringPath: PromoteFixtures.answeringPromote(404, #"{"error": "Not Found"}"#)
        )
        let model = await PromoteFixtures.loaded(api)
        model.toggle(try Self.goal(of: model))
        model.promotion.toggle(4901)

        await model.promote()

        #expect(sent.count(of: PromoteFixtures.promoteID) == 1)
        #expect(model.promotion.notice == .gone)
        #expect(model.grouped.goalIDs.isEmpty)
        #expect(model.promotion.goals.isEmpty)
        #expect(model.promotion.selected == [4901])
    }

    // MARK: Ready

    @Test("Ready, seen before a goal moved, shows the goal heading its moved tasks after")
    func readyHeadsMovedTasks() async throws {
        let sent = HeardRequests()
        let before = try BoardFixtures.columnData(editing: { data in
            data["tasks"] = [[String: Any]]()
            data["goals"] = [[String: Any]]()
        })
        let after = try BoardFixtures.columnData(editing: { data in
            let tasks = try #require(data["tasks"] as? [[String: Any]])
            data["tasks"] = tasks.filter { $0["parent_id"] as? Int == Self.goalID }
        })
        let api = try PromoteFixtures.api(sent: sent, replacing: try FixtureAPI.goalPromoted, answeringPath: { operation, path in
            guard operation == Operations.GetMyBoardColumn.id, path.contains("/Ready") else { return nil }
            return (200, sent.count(of: PromoteFixtures.promoteID) == 0 ? before : after)
        })
        let model = await PromoteFixtures.loaded(api)
        await model.choose(.ready)
        try #require(model.grouped.goalIDs.isEmpty)
        await model.choose(.backlog)

        model.toggle(try Self.goal(of: model))
        await model.promote()
        #expect(model.promotion.notice == .moved(count: 2, alreadyReady: 0))
        await model.choose(.ready)

        #expect(model.grouped.goalIDs == [Self.goalID])
        #expect(model.grouped.taskIDs(of: Self.goalID) == [4902, 4903])
    }

    // MARK: Pages

    @Test("a goal's task on a later page is let go as the page comes, and moves with the goal")
    func laterPageTaskAbsorbed() async throws {
        let api = try PromoteFixtures.api(answeringPath: try PromoteFixtures.answeringTwoPages(under: Self.goalID))
        let model = await PromoteFixtures.loaded(api)
        // W2799 is picked on its own before any page has shown it, so no
        // goal is known for it and picking the goal keeps it, until its page
        // shows it under the goal.
        model.promotion.toggle(4999)
        model.toggle(try Self.goal(of: model))
        #expect(model.promotion.selected == [4999])

        await model.loadMore()

        let later = try #require(model.cards.first { $0.id == 4999 })
        #expect(model.promotion.isPicked(4999, goal: later.parentID))
        #expect(model.canToggle(later) == false)
        #expect(model.promotion.selected.isEmpty)
        #expect(model.grouped.taskIDs(of: Self.goalID) == [4902, 4903, 4999])
    }

    @Test("picking a goal lets go of its task picked on a page a reload no longer shows")
    func goalTakesTaskOffShownPages() async throws {
        let sent = HeardRequests()
        let api = try PromoteFixtures.api(
            sent: sent,
            answeringPath: try PromoteFixtures.answeringTwoPages(under: Self.goalID)
        )
        let model = await PromoteFixtures.loaded(api)
        await model.loadMore()
        model.toggle(try #require(model.cards.first { $0.id == 4999 }))

        // A pull to refresh shows the first page again and keeps the pick.
        await model.load()
        try #require(model.cards.contains { $0.id == 4999 } == false)
        try #require(model.promotion.selected == [4999])

        model.toggle(try Self.goal(of: model))
        #expect(model.promotion.selected.isEmpty)
        #expect(model.promotion.count == 1)

        await model.promote()

        let promotes = try sent.promotes()
        try #require(promotes.count == 1)
        let heard = try #require(promotes.first)
        #expect(heard.ids == nil)
        #expect(heard.goalIDs == [Self.goalID])
    }

    @Test("picking a goal keeps a picked card a reload shows outside it")
    func goalKeepsCardMovedOffIt() async throws {
        let sent = HeardRequests()
        let reloaded = OSAllocatedUnfairLock(initialState: false)
        // On the reload W2714 (4902) has left G88 and stands alone.
        let moved = try BoardFixtures.columnData { data in
            var tasks = try #require(data["tasks"] as? [[String: Any]])
            let index = try #require(tasks.firstIndex { $0["id"] as? Int == 4902 })
            tasks[index]["parent_id"] = NSNull()
            data["tasks"] = tasks
        }
        let api = try PromoteFixtures.api(sent: sent, answering: { operation in
            operation == Operations.GetMyBoardColumn.id && reloaded.withLock({ $0 }) ? moved : nil
        })
        let model = await PromoteFixtures.loaded(api)
        model.toggle(try #require(model.cards.first { $0.id == 4902 }))

        reloaded.withLock { $0 = true }
        await model.load()
        try #require(model.grouped.taskIDs(of: Self.goalID) == [4903])

        model.toggle(try Self.goal(of: model))
        #expect(model.promotion.selected == [4902])
        #expect(model.promotion.count == 2)

        await model.promote()

        let promotes = try sent.promotes()
        try #require(promotes.count == 1)
        let heard = try #require(promotes.first)
        #expect(heard.ids == [4902])
        #expect(heard.goalIDs == [Self.goalID])
    }

    @Test("a reload whose whole column has no card of a picked goal lets go of it")
    func reloadDropsGoneGoal() async throws {
        let reloaded = OSAllocatedUnfairLock(initialState: false)
        let without = try #require(try FixtureAPI.boardColumnWithoutGoal[Operations.GetMyBoardColumn.id])
        let api = try PromoteFixtures.api(answering: { operation in
            operation == Operations.GetMyBoardColumn.id && reloaded.withLock({ $0 }) ? without : nil
        })
        let model = await PromoteFixtures.loaded(api)
        model.toggle(try Self.goal(of: model))
        model.promotion.toggle(4901)

        reloaded.withLock { $0 = true }
        await model.load()

        #expect(model.grouped.goalIDs.isEmpty)
        #expect(model.promotion.goals.isEmpty)
        #expect(model.promotion.selected == [4901])
    }

    @Test("a reload whose first page has no card of a picked goal keeps it while more pages wait")
    func reloadKeepsGoalOnLaterPage() async throws {
        let reloaded = OSAllocatedUnfairLock(initialState: false)
        let partial = try PromoteFixtures.firstPage(without: Self.goalID)
        let api = try PromoteFixtures.api(answering: { operation in
            operation == Operations.GetMyBoardColumn.id && reloaded.withLock({ $0 }) ? partial : nil
        })
        let model = await PromoteFixtures.loaded(api)
        model.toggle(try Self.goal(of: model))

        reloaded.withLock { $0 = true }
        await model.load()

        #expect(model.grouped.goalIDs.isEmpty)
        #expect(model.promotion.goals == [Self.goalID])
    }

    @Test("a goal gone before the promote is let go once the reload has paged through the whole column")
    func archivedGoalDroppedAfterPaging() async throws {
        let promoted = OSAllocatedUnfairLock(initialState: false)
        let first = try PromoteFixtures.firstPage(without: Self.goalID)
        let last = try BoardFixtures.columnData { data in
            data["tasks"] = [[String: Any]]()
            data["goals"] = [[String: Any]]()
            data["page"] = 2
            data["next_page"] = NSNull()
        }
        let promote = PromoteFixtures.answeringPromote(404, #"{"error": "Not Found"}"#)
        let api = FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            onSend: { operation, _ in
                if operation == PromoteFixtures.promoteID { promoted.withLock { $0 = true } }
            },
            answeringPath: { operation, path in
                if let answer = promote(operation, path) { return answer }
                guard operation == Operations.GetMyBoardColumn.id, promoted.withLock({ $0 }) else { return nil }
                return (200, path.contains("page=2") ? last : first)
            }
        )
        let model = await PromoteFixtures.loaded(api)
        model.toggle(try Self.goal(of: model))
        model.promotion.toggle(4901)

        // The reload's first page says more wait, so it cannot show the goal
        // is gone; the last page, which the reload asks for while the goal is
        // not shown, can.
        await model.promote()

        #expect(model.promotion.notice == .gone)
        #expect(model.nextPage == nil)
        #expect(model.grouped.goalIDs.isEmpty)
        #expect(model.promotion.goals.isEmpty)
        #expect(model.promotion.selected == [4901])
    }

    @Test("absorb lets go of a card picked before its goal was")
    func absorbLetsGo() throws {
        let promotion = BoardPromotion()
        promotion.toggle(4999)
        promotion.toggle(4901)
        promotion.toggleGoal(Self.goalID, tasks: [])

        promotion.absorb([
            try BoardFixtures.card(4999, "W2799", goal: Self.goalID),
            try BoardFixtures.card(4901, "D431", goal: nil),
        ])

        #expect(promotion.selected == [4901])
        #expect(promotion.goals == [Self.goalID])
    }

    // MARK: What each row's check shows

    @Test("a card's check says it moves with its picked goal, and nothing otherwise")
    func cardPickHint() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api())
        let underGoal = try #require(model.cards.first { $0.id == 4902 })
        let alone = try #require(model.cards.first { $0.id == 4901 })
        #expect(model.pickHint(for: underGoal) == nil)
        #expect(model.pickHint(for: alone) == nil)

        model.toggle(try Self.goal(of: model))

        #expect(model.pickHint(for: underGoal)?.key == LocalizedStringResource.boardsPromoteWithGoal.key)
        #expect(model.pickHint(for: alone) == nil)
        #expect(model.goalPickHint.key == LocalizedStringResource.boardsPromoteGoalHint.key)
    }

    @Test("each Backlog row's check shows the model's state and its tap acts on it")
    func rowPicks() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api())
        let goal = try Self.goal(of: model)
        let underGoal = try #require(model.cards.first { $0.id == 4902 })
        let goalPick = try #require(model.pick(for: .goal(goal)))
        #expect(goalPick.isSelected == false)
        #expect(goalPick.isEnabled)
        #expect(goalPick.ring == Color(.lineInput))
        #expect(goalPick.traits.contains(.isSelected) == false)
        #expect(goalPick.hintText == Text(.boardsPromoteGoalHint))

        goalPick.toggle()

        #expect(model.promotion.goals == [Self.goalID])
        let picked = try #require(model.pick(for: .goal(goal)))
        #expect(picked.isSelected)
        #expect(picked.traits.contains(.isSelected))
        let taskPick = try #require(model.pick(for: .task(underGoal, underGoal: true)))
        #expect(taskPick.isSelected)
        #expect(taskPick.isEnabled == false)
        #expect(taskPick.ring == ColorToken.line.color)
        #expect(taskPick.hintText == Text(.boardsPromoteWithGoal))
        taskPick.toggle()
        #expect(model.promotion.selected.isEmpty)

        let alone = try #require(model.cards.first { $0.id == 4901 })
        let alonePick = try #require(model.pick(for: .task(alone, underGoal: false)))
        #expect(alonePick.hintText == Text(verbatim: ""))
        alonePick.toggle()
        #expect(model.promotion.selected == [4901])
    }

    @Test("no row has a check where nothing can be picked")
    func noPickOutsideBacklog() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api())
        await model.choose(.ready)

        #expect(model.pick(for: .goal(try Self.goal(of: model))) == nil)
        let card = try #require(model.cards.first)
        #expect(model.pick(for: .task(card, underGoal: true)) == nil)
        #expect(model.pick(for: .task(card, underGoal: false)) == nil)
    }

    @Test("two picks are equal on their state alone, whatever their toggles")
    func pickEqualOnState() {
        let pick = BoardPick(isSelected: true, isEnabled: true, hint: .boardsPromoteGoalHint) {}
        #expect(pick == BoardPick(isSelected: true, isEnabled: true, hint: .boardsPromoteGoalHint) {})
        #expect(pick != BoardPick(isSelected: false, isEnabled: true, hint: .boardsPromoteGoalHint) {})
        #expect(pick != BoardPick(isSelected: true, isEnabled: false, hint: .boardsPromoteGoalHint) {})
        #expect(pick != BoardPick(isSelected: true, isEnabled: true, hint: .boardsPromoteWithGoal) {})
        #expect(pick != BoardPick(isSelected: true, isEnabled: true, hint: nil) {})
    }

    @Test("a card's toggle changes nothing where its check cannot change")
    func cardToggleGuarded() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api())
        let goal = try Self.goal(of: model)
        let underGoal = try #require(model.cards.first { $0.id == 4902 })
        model.toggle(goal)
        model.toggle(underGoal)
        #expect(model.promotion.selected.isEmpty)
        #expect(model.promotion.isGoalSelected(Self.goalID))

        let alone = try #require(model.cards.first { $0.id == 4901 })
        model.toggle(alone)
        #expect(model.promotion.selected == [4901])

        await model.choose(.ready)
        let ready = try #require(model.cards.first)
        model.toggle(ready)
        #expect(model.promotion.selected.isEmpty)
    }

    // MARK: Where a goal can be picked

    @Test("a goal can be picked only in an editable Backlog")
    func onlyEditableBacklog() async throws {
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api())
        model.toggle(try Self.goal(of: model))

        await model.choose(.ready)
        #expect(model.promotion.goals.isEmpty)
        let readyGoal = try Self.goal(of: model)
        #expect(model.canToggle(readyGoal) == false)
        model.toggle(readyGoal)
        #expect(model.promotion.goals.isEmpty)

        // Partner launch, which the person may only read, answers with the
        // same Backlog page, G88 included.
        await model.open(boardID: 31)
        #expect(model.header?.isReadOnly == true)
        let readOnlyGoal = try Self.goal(of: model)
        #expect(model.canPick == false)
        #expect(model.canToggle(readOnlyGoal) == false)
    }

    @Test("offline a goal can still be picked, but Move waits for a connection")
    func offlineGoalPick() async throws {
        let connection = ConnectivitySwitch(online: true)
        let sent = HeardRequests()
        let model = await PromoteFixtures.loaded(try PromoteFixtures.api(sent: sent), connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }

        connection.set(online: false)
        await waitUntil { model.isOffline }
        let goal = try Self.goal(of: model)
        #expect(model.canToggle(goal))
        model.toggle(goal)
        #expect(model.promotion.goals == [Self.goalID])
        #expect(model.canMove == false)
        await model.promote()
        #expect(sent.count(of: PromoteFixtures.promoteID) == 0)

        connection.set(online: true)
        await waitUntil { model.canMove }
        #expect(model.promotion.goals == [Self.goalID])
    }

    // MARK: Races

    @Test("BoardPromotion drops an answer that came back after reset")
    func staleAnswerDropped() async throws {
        let gate = RequestGate()
        let sent = HeardRequests()
        let model = await PromoteFixtures.loaded(
            try PromoteFixtures.api(sent: sent, replacing: try FixtureAPI.goalPromoted, hold: { operation in
                if operation == PromoteFixtures.promoteID { await gate.wait() }
            })
        )
        let goal = try Self.goal(of: model)
        model.toggle(goal)

        let promoting = Task { await model.promote() }
        await gate.untilHeld()
        #expect(model.promotion.isPromoting)
        // The goal cannot be put back while its promote is on its way.
        #expect(model.canToggle(goal) == false)

        model.promotion.reset()
        #expect(model.promotion.goals.isEmpty)
        gate.open()
        await promoting.value

        #expect(model.promotion.notice == nil)
        #expect(model.promotion.isEmpty)
        #expect(model.promotion.isPromoting == false)
        #expect(sent.count(of: PromoteFixtures.promoteID) == 1)
    }
}
