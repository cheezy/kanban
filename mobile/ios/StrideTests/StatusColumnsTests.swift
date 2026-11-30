import Testing

@testable import Stride

/// How the Agents tab's stack reads as the iPad's status columns, and how a
/// change in a column writes it back.
@Suite(.timeLimit(.minutes(1)))
struct StatusColumnsTests {
    private static let task = TaskTarget(taskID: 31, boardID: 7)

    @Test("an empty stack picks nothing")
    func emptyStack() {
        let columns = StatusColumns(path: [])

        #expect(columns.selection == nil)
        #expect(columns.detailPath.isEmpty)
        #expect(columns.sheetTask == nil)
        #expect(columns.path.isEmpty)
    }

    @Test("a target or goal first is the selection", arguments: [AppRoute.target(5), .goal(4790)])
    func pickableFirst(route: AppRoute) {
        let columns = StatusColumns(path: [route, .review(88)])

        #expect(columns.selection == route)
        #expect(columns.detailPath == [.review(88)])
        #expect(columns.sheetTask == nil)
    }

    @Test("a stack that starts elsewhere has no selection and shows in the detail")
    func unpickableFirst() {
        let columns = StatusColumns(path: [.review(88), .goal(4790)])

        #expect(columns.selection == nil)
        #expect(columns.detailPath == [.review(88), .goal(4790)])
    }

    @Test("only a task last is the sheet")
    func taskLastIsTheSheet() {
        let last = StatusColumns(path: [.goal(4790), .task(Self.task)])
        #expect(last.sheetTask == Self.task)
        #expect(last.detailPath.isEmpty)

        let middle = StatusColumns(path: [.goal(4790), .task(Self.task), .review(88)])
        #expect(middle.sheetTask == nil)
        #expect(middle.detailPath == [.task(Self.task), .review(88)])
    }

    @Test(
        "the columns write back the stack they read",
        arguments: [
            [AppRoute](),
            [.goal(4790)],
            [.target(5), .goal(4790), .task(task)],
            [.task(task)],
            [.review(88), .task(task)],
        ]
    )
    func roundTrip(path: [AppRoute]) {
        #expect(StatusColumns(path: path).path == path)
    }

    @Test("closing the sheet drops only the task")
    func closingTheSheet() {
        var columns = StatusColumns(path: [.target(5), .goal(4790), .task(Self.task)])

        columns.sheetTask = nil

        #expect(columns.path == [.target(5), .goal(4790)])
    }

    @Test("going back in the detail keeps the selection")
    func goingBackInTheDetail() {
        var columns = StatusColumns(path: [.target(5), .goal(4790), .review(88)])

        columns.detailPath.removeLast()

        #expect(columns.path == [.target(5), .goal(4790)])
    }
}
