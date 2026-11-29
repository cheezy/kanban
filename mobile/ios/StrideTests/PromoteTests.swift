import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// Promoting Backlog cards to Ready (design 6.9): what is sent, when Move can
/// be tapped, and what each answer leaves picked and says.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PromoteTests {
    private nonisolated static let promoteID = Operations.PromoteMyBoardTasks.id
    private static let english = Locale(identifier: "en")
    private static let german = Locale(identifier: "de")

    /// What the client sent, in order.
    private final class Sent: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: [(String, Data?)]())

        func hear(_ operation: String, _ body: Data?) {
            state.withLock { $0.append((operation, body)) }
        }

        func count(of operation: String) -> Int {
            state.withLock { $0.filter { $0.0 == operation }.count }
        }

        /// The promote bodies sent, as task ids and the switch.
        func promotes() throws -> [(ids: [Int], needsReview: Bool)] {
            try state.withLock { $0 }.filter { $0.0 == PromoteTests.promoteID }.map { _, body in
                let data = try #require(body)
                let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
                return (try #require(json["task_ids"] as? [Int]), try #require(json["needs_review"] as? Bool))
            }
        }
    }

    // MARK: Fixtures

    private static func api(
        sent: Sent = Sent(),
        isOffline: @escaping @Sendable () -> Bool = { false },
        answering answer: @escaping @Sendable (String) -> Data? = { _ in nil },
        answeringPath pathAnswer: @escaping @Sendable (String, String) -> (status: Int, body: Data)? = { _, _ in nil },
        hold: @escaping @Sendable (String) async -> Void = { _ in }
    ) throws -> FixtureAPI {
        FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            isOffline: isOffline,
            onSend: { sent.hear($0, $1) },
            answering: answer,
            answeringPath: pathAnswer,
            hold: hold
        )
    }

    /// The Mobile board's Backlog, which the person may change.
    private static func loaded(
        _ api: FixtureAPI,
        connectivity: Connectivity = ConnectivitySwitch(online: true).connectivity
    ) async -> BoardsModel {
        let model = BoardsModel(api: api.client, connectivity: connectivity)
        await model.load()
        return model
    }

    /// A promote answered with `status` and `body`.
    private static func answeringPromote(
        _ status: Int,
        _ body: String
    ) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        { operation, _ in operation == promoteID ? (status, Data(body.utf8)) : nil }
    }

    /// The Backlog page with `removed` gone, as after someone else moved it.
    private static func column(without removed: Int) throws -> Data {
        let page = try #require(try FixtureAPI.boardsAcrossWorkspaces[Operations.GetMyBoardColumn.id])
        var body = try #require(try JSONSerialization.jsonObject(with: page) as? [String: Any])
        var data = try #require(body["data"] as? [String: Any])
        let tasks = try #require(data["tasks"] as? [[String: Any]])
        data["tasks"] = tasks.filter { $0["id"] as? Int != removed }
        body["data"] = data
        return try JSONSerialization.data(withJSONObject: body)
    }

    // MARK: Promoting

    @Test("promotes the selected tasks with needs_review")
    func promotesWithNeedsReview() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        #expect(model.cards.map(\.id) == [4901, 4902, 4903, 4904, 4905])

        // Picked out of order; sent in the column's order.
        model.promotion.toggle(4903)
        model.promotion.toggle(4901)
        model.promotion.needsReview = true
        #expect(model.canMove)
        let listsBefore = sent.count(of: Operations.ListMyBoards.id)

        await model.promote()

        let promotes = try sent.promotes()
        #expect(promotes.count == 1)
        #expect(promotes.first?.ids == [4901, 4903])
        #expect(promotes.first?.needsReview == true)
        // The fixture moved one task and found one already in Ready.
        #expect(model.promotion.notice == .moved(count: 1, alreadyReady: 1))
        #expect(model.promotion.count == 0)
        #expect(model.promotion.needsReview == false)
        #expect(model.promotion.isPromoting == false)
        // The counts changed, so the boards and the column are asked again.
        #expect(sent.count(of: Operations.ListMyBoards.id) == listsBefore + 1)
    }

    @Test("needs_review is sent false unless the switch is on")
    func needsReviewOff() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        model.promotion.toggle(4902)

        await model.promote()

        #expect(try sent.promotes().map(\.needsReview) == [false])
    }

    @Test("selecting every card sends them all")
    func selectingEveryCard() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        for card in model.cards.reversed() { model.promotion.toggle(card.id) }
        #expect(model.promotion.count == 5)

        await model.promote()

        #expect(try sent.promotes().map(\.ids) == [[4901, 4902, 4903, 4904, 4905]])
    }

    @Test("a second tap on a card puts it back")
    func toggleBack() async throws {
        let model = await Self.loaded(try Self.api())
        model.promotion.toggle(4901)
        model.promotion.toggle(4901)

        #expect(model.promotion.count == 0)
        #expect(model.promotion.isSelected(4901) == false)
    }

    @Test("Move is hidden with nothing selected")
    func moveHiddenWithNothingSelected() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))

        // The cards can be picked, but with none picked there is no bar.
        #expect(model.canPick)
        #expect(model.promotion.count == 0)
        #expect(model.showsPromoteBar == false)
        #expect(model.canMove == false)

        await model.promote()
        #expect(sent.count(of: Self.promoteID) == 0)

        // One pick shows the bar, with Move ready.
        model.promotion.toggle(4901)
        #expect(model.showsPromoteBar)
        #expect(model.canMove)
    }

    @Test("no more than 100 cards can be picked, as one promote takes")
    func selectionCapped() async throws {
        let model = await Self.loaded(try Self.api())
        let first = try #require(model.cards.first)
        let second = try #require(model.cards.dropFirst().first)
        model.promotion.toggle(first.id)
        for id in 1...(BoardPromotion.limit - 1) { model.promotion.toggle(id) }
        #expect(model.promotion.count == 100)

        // Full: another card cannot be picked, but a picked one can go back.
        #expect(model.canToggle(second) == false)
        model.promotion.toggle(second.id)
        #expect(model.promotion.isSelected(second.id) == false)
        #expect(model.canToggle(first))

        model.promotion.toggle(first.id)
        #expect(model.promotion.count == 99)
        #expect(model.canToggle(second))
    }

    @Test("Clear drops the selection and the switch")
    func clearDrops() async throws {
        let model = await Self.loaded(try Self.api())
        model.promotion.toggle(4901)
        model.promotion.needsReview = true

        model.promotion.clear()

        #expect(model.promotion.count == 0)
        #expect(model.promotion.needsReview == false)
        #expect(model.canMove == false)
    }

    // MARK: Where cards can be picked

    @Test("a read-only board's cards cannot be picked or moved")
    func readOnlyBoard() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent))
        await model.open(boardID: 31)
        #expect(model.header?.isReadOnly == true)

        model.promotion.toggle(4901)
        #expect(model.canPick == false)
        #expect(model.showsPromoteBar == false)
        #expect(model.canMove == false)
        let card = try #require(model.cards.first)
        #expect(model.canToggle(card) == false)

        await model.promote()
        #expect(sent.count(of: Self.promoteID) == 0)
    }

    @Test("only Backlog cards can be picked, and another column drops the selection")
    func onlyBacklog() async throws {
        let model = await Self.loaded(try Self.api())
        model.promotion.toggle(4901)
        model.promotion.needsReview = true

        await model.choose(.ready)

        #expect(model.canPick == false)
        let card = try #require(model.cards.first)
        #expect(model.canToggle(card) == false)
        #expect(model.promotion.count == 0)
        #expect(model.promotion.needsReview == false)

        await model.choose(.backlog)
        #expect(model.canPick)
        #expect(model.promotion.count == 0)
    }

    @Test("a sign-out drops the selection")
    func signOutDrops() async throws {
        let model = await Self.loaded(try Self.api())
        model.promotion.toggle(4901)

        model.forget()

        #expect(model.promotion.count == 0)
        #expect(model.canPick == false)
    }

    // MARK: Offline

    @Test("offline disables Move")
    func offlineDisablesMove() async throws {
        let connection = ConnectivitySwitch(online: true)
        let sent = Sent()
        let model = await Self.loaded(try Self.api(sent: sent), connectivity: connection.connectivity)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await waitUntil { connection.isListening }

        model.promotion.toggle(4901)
        #expect(model.canMove)

        connection.set(online: false)
        await waitUntil { model.isOffline }
        // The cards can still be picked; only Move waits for a connection.
        #expect(model.canPick)
        #expect(model.canMove == false)
        await model.promote()
        #expect(sent.count(of: Self.promoteID) == 0)

        connection.set(online: true)
        await waitUntil { model.canMove }
        #expect(model.promotion.isSelected(4901))
    }

    @Test("a server that cannot be reached disables Move")
    func unreachableDisablesMove() async throws {
        let offline = OSAllocatedUnfairLock(initialState: false)
        let model = await Self.loaded(try Self.api(isOffline: { offline.withLock { $0 } }))
        model.promotion.toggle(4901)

        offline.withLock { $0 = true }
        await model.load()

        #expect(model.isOffline)
        #expect(model.canMove == false)
    }

    // MARK: Refusals

    @Test("a partial failure keeps the failed tasks selected")
    func partialFailureKeepsSelection() async throws {
        let sent = Sent()
        let refusal = #"{"error": "not_promotable", "message": "W2714 is a goal.", "task_ids": [4902]}"#
        let model = await Self.loaded(
            try Self.api(sent: sent, answeringPath: Self.answeringPromote(422, refusal))
        )
        model.promotion.toggle(4901)
        model.promotion.toggle(4902)
        model.promotion.needsReview = true

        await model.promote()

        #expect(sent.count(of: Self.promoteID) == 1)
        #expect(model.promotion.notice == .notPromotable(count: 1))
        // Nothing moved, so the selection and the switch stay for another try.
        #expect(model.promotion.selected == [4901, 4902])
        #expect(model.promotion.needsReview)
        #expect(model.promotion.isPromoting == false)
        #expect(model.canMove)
    }

    @Test("a task moved by someone else before the promote leaves the selection")
    func movedElsewhereLeaves() async throws {
        let promoted = OSAllocatedUnfairLock(initialState: false)
        let refusal = #"{"error": "not_promotable", "message": "W2714 moved.", "task_ids": [4902]}"#
        let movedColumn = try Self.column(without: 4902)
        let sent = Sent()
        let api = FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            onSend: { operation, body in
                sent.hear(operation, body)
                if operation == Self.promoteID { promoted.withLock { $0 = true } }
            },
            answering: { operation in
                operation == Operations.GetMyBoardColumn.id && promoted.withLock({ $0 }) ? movedColumn : nil
            },
            answeringPath: Self.answeringPromote(422, refusal)
        )
        let model = await Self.loaded(api)
        model.promotion.toggle(4901)
        model.promotion.toggle(4902)

        await model.promote()

        // The column came again without the moved card, which left the
        // selection; the other stays picked.
        #expect(model.cards.map(\.id) == [4901, 4903, 4904, 4905])
        #expect(model.promotion.selected == [4901])
        #expect(model.promotion.notice == .notPromotable(count: 1))
    }

    @Test("a refresh lets go of a pick that someone else moved")
    func refreshDropsMovedPick() async throws {
        let moved = OSAllocatedUnfairLock(initialState: false)
        let movedColumn = try Self.column(without: 4902)
        let model = await Self.loaded(
            try Self.api(answering: { operation in
                operation == Operations.GetMyBoardColumn.id && moved.withLock({ $0 }) ? movedColumn : nil
            })
        )
        model.promotion.toggle(4901)
        model.promotion.toggle(4902)
        moved.withLock { $0 = true }

        await model.load()

        #expect(model.cards.map(\.id) == [4901, 4903, 4904, 4905])
        #expect(model.promotion.selected == [4901])
    }

    /// A Backlog of two pages: the fixture's five cards, then W2799 (4999),
    /// which the second page holds while `secondHolds` says so. The promote
    /// is refused, so the picks stay for the reload to check.
    private static func twoPages(secondHolds: @escaping @Sendable () -> Bool, sent: Sent) throws -> FixtureAPI {
        let page = try #require(try FixtureAPI.boardsAcrossWorkspaces[Operations.GetMyBoardColumn.id])
        let body = try #require(try JSONSerialization.jsonObject(with: page) as? [String: Any])
        let data = try #require(body["data"] as? [String: Any])
        let tasks = try #require(data["tasks"] as? [[String: Any]])
        var later = try #require(tasks.first)
        later["id"] = 4999
        later["identifier"] = "W2799"
        func encoded(_ tasks: [[String: Any]], page: Int, next: Int?) throws -> Data {
            var data = data
            data["tasks"] = tasks
            data["page"] = page
            data["next_page"] = next.map { $0 as Any } ?? NSNull()
            var body = body
            body["data"] = data
            return try JSONSerialization.data(withJSONObject: body)
        }
        let first = try encoded(tasks, page: 1, next: 2)
        let held = try encoded([later], page: 2, next: nil)
        let empty = try encoded([], page: 2, next: nil)
        let refusal = Data(#"{"error": "wip_limit_reached", "message": "Ready is full."}"#.utf8)
        return FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            onSend: { sent.hear($0, $1) },
            answeringPath: { operation, path in
                if operation == promoteID { return (422, refusal) }
                guard operation == Operations.GetMyBoardColumn.id else { return nil }
                guard path.contains("page=2") else { return (200, first) }
                return (200, secondHolds() ? held : empty)
            }
        )
    }

    @Test("a pick from a later page stays through a reload and is sent")
    func laterPagePickKept() async throws {
        let sent = Sent()
        let model = await Self.loaded(try Self.twoPages(secondHolds: { true }, sent: sent))
        await model.loadMore()
        #expect(model.cards.last?.id == 4999)
        model.promotion.toggle(4999)
        model.promotion.toggle(4901)

        // A refresh shows the first page alone; the later pick stays.
        await model.load()
        #expect(model.cards.map(\.id).contains(4999) == false)
        #expect(model.promotion.selected == [4901, 4999])

        await model.promote()

        #expect(try sent.promotes().map(\.ids) == [[4901, 4999]])
        // Nothing moved; the reload asked for the second page again to find
        // the pick, which stays.
        #expect(model.cards.last?.id == 4999)
        #expect(model.promotion.selected == [4901, 4999])
    }

    @Test("a pick that left a later page leaves the selection after a promote")
    func laterPagePickLeft() async throws {
        let holds = OSAllocatedUnfairLock(initialState: true)
        let sent = Sent()
        let model = await Self.loaded(try Self.twoPages(secondHolds: { holds.withLock { $0 } }, sent: sent))
        await model.loadMore()
        model.promotion.toggle(4999)
        model.promotion.toggle(4901)
        holds.withLock { $0 = false }

        await model.promote()

        #expect(model.cards.map(\.id).contains(4999) == false)
        #expect(model.promotion.selected == [4901])
    }

    /// An answer that moves nothing, and the notice it shows.
    struct Refusal: Sendable, CustomTestStringConvertible {
        let status: Int
        let body: String
        let notice: PromoteNotice

        var testDescription: String { "\(status) \(body)" }
    }

    @Test(
        "each answer that moves nothing has its own notice",
        arguments: [
            Refusal(status: 422, body: #"{"error": "wip_limit_reached", "message": "Ready is full."}"#, notice: .full),
            Refusal(status: 422, body: #"{"error": "no_ready_column", "message": "No Ready."}"#, notice: .noReadyColumn),
            Refusal(status: 422, body: #"{"error": "update_failed", "message": "Failed."}"#, notice: .failed),
            Refusal(status: 422, body: #"{"error": "something_new", "message": "New."}"#, notice: .failed),
            // A refusal that names no task counts the tasks sent.
            Refusal(status: 422, body: #"{"error": "not_promotable", "message": "No."}"#, notice: .notPromotable(count: 2)),
            Refusal(status: 422, body: #"{"errors": {"task_ids": ["can't be blank"]}}"#, notice: .failed),
            Refusal(status: 409, body: #"{"error": "conflict", "message": "Moved at the same time."}"#, notice: .conflict),
            Refusal(status: 403, body: #"{"error": "Forbidden", "message": "This needs write access."}"#, notice: .forbidden),
            Refusal(status: 404, body: #"{"error": "Not Found"}"#, notice: .gone),
            Refusal(status: 500, body: #"{"error": "Internal Server Error"}"#, notice: .failed),
        ]
    )
    func refusalNotices(refusal: Refusal) async throws {
        let model = await Self.loaded(try Self.api(answeringPath: Self.answeringPromote(refusal.status, refusal.body)))
        model.promotion.toggle(4901)
        model.promotion.toggle(4903)

        await model.promote()

        #expect(model.promotion.notice == refusal.notice)
        #expect(model.promotion.notice?.isProblem == true)
        #expect(model.promotion.selected == [4901, 4903])
        #expect(model.promotion.isPromoting == false)
    }

    @Test("closing the notice clears it")
    func dismissNotice() async throws {
        let model = await Self.loaded(try Self.api())
        model.promotion.toggle(4901)
        await model.promote()
        #expect(model.promotion.notice != nil)

        model.promotion.dismissNotice()

        #expect(model.promotion.notice == nil)
    }

    // MARK: Races

    @Test("a promote whose answer lands after another column was chosen is dropped")
    func staleAnswerDropped() async throws {
        let gate = RequestGate()
        let sent = Sent()
        let model = await Self.loaded(
            try Self.api(sent: sent, hold: { operation in
                if operation == Self.promoteID { await gate.wait() }
            })
        )
        model.promotion.toggle(4901)

        let promoting = Task { await model.promote() }
        await gate.untilHeld()
        #expect(model.promotion.isPromoting)
        #expect(model.canMove == false)
        let card = try #require(model.cards.dropFirst().first)
        #expect(model.canToggle(card) == false)
        // A tap on a card or Clear while a promote is on its way does nothing.
        model.promotion.toggle(4902)
        model.promotion.clear()
        #expect(model.promotion.selected == [4901])

        await model.choose(.ready)
        // Back on the Backlog, the first promote may still be moving tasks,
        // so no card can be picked and no second promote starts.
        await model.choose(.backlog)
        #expect(model.promotion.isPromoting)
        model.promotion.toggle(4902)
        #expect(model.promotion.count == 0)
        let listsBefore = sent.count(of: Operations.ListMyBoards.id)
        gate.open()
        await promoting.value

        #expect(model.promotion.notice == nil)
        #expect(model.promotion.count == 0)
        #expect(model.promotion.isPromoting == false)
        #expect(sent.count(of: Self.promoteID) == 1)
        // A dropped answer asks for nothing more.
        #expect(sent.count(of: Operations.ListMyBoards.id) == listsBefore)
    }

    // MARK: The notice's text

    @Test(
        "the notice says what moved",
        arguments: [
            (PromoteNotice.moved(count: 1, alreadyReady: 0), "Moved 1 task to Ready."),
            (.moved(count: 2, alreadyReady: 0), "Moved 2 tasks to Ready."),
            (.moved(count: 2, alreadyReady: 1), "Moved 2 tasks to Ready. 1 was already in Ready."),
            (.moved(count: 0, alreadyReady: 2), "2 were already in Ready."),
            (.notPromotable(count: 2), "2 selected tasks can't move to Ready any more, so nothing moved."),
            (.conflict, "Someone else moved a task at the same time, so nothing moved. Try again."),
            (.forbidden, "You can't move tasks on this board."),
            (.full, "Ready has no room for these tasks under its WIP limit, so nothing moved."),
            (.noReadyColumn, "This board has no Ready column, so nothing moved."),
            (.gone, "A selected task was archived or moved to another board, so nothing moved."),
            (.failed, "The tasks couldn't be moved. Try again."),
        ]
    )
    func englishText(notice: PromoteNotice, text: String) {
        #expect(notice.text(in: Self.english).resolved(in: Self.english) == text)
    }

    @Test("the notice reads German in German")
    func germanText() {
        let both = PromoteNotice.moved(count: 2, alreadyReady: 1).text(in: Self.german).resolved(in: Self.german)
        #expect(both.hasPrefix("2 Aufgaben nach Bereit verschoben."))
        #expect(both.hasSuffix("1 war schon in Bereit."))

        let refused = PromoteNotice.notPromotable(count: 1).text(in: Self.german).resolved(in: Self.german)
        #expect(refused == "1 ausgewählte Aufgabe kann nicht mehr nach Bereit, daher wurde nichts verschoben.")
    }

    @Test("only a move is not a problem")
    func onlyMoveIsNotAProblem() {
        #expect(PromoteNotice.moved(count: 1, alreadyReady: 0).isProblem == false)
        #expect(PromoteNotice.conflict.isProblem)
    }
}
