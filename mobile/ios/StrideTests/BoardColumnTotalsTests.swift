import Testing

@testable import Stride

/// Which answer a Boards chip counts: a column's own total, or the list's
/// count, whichever set out last (D496).
struct BoardColumnTotalsTests {
    @Test("a column's total is kept for its board alone")
    func keepsPerBoard() {
        var totals = BoardColumnTotals()
        totals.record(4, column: .ready, boardID: 13, ask: 1)
        totals.record(7, column: .backlog, boardID: 12, ask: 2)

        #expect(totals.totals(of: 13) == [.ready: 4])
        #expect(totals.totals(of: 12) == [.backlog: 7])
        #expect(totals.totals(of: 20).isEmpty)
    }

    @Test("a newer total for a column replaces it, an older one never does")
    func newerTotalWins() {
        var totals = BoardColumnTotals()
        totals.record(4, column: .ready, boardID: 13, ask: 3)
        totals.record(9, column: .ready, boardID: 13, ask: 2)
        #expect(totals.totals(of: 13) == [.ready: 4])

        totals.record(1, column: .ready, boardID: 13, ask: 5)
        #expect(totals.totals(of: 13) == [.ready: 1])
    }

    @Test("a list that set out later drops the totals that set out before it")
    func laterListReplaces() {
        var totals = BoardColumnTotals()
        totals.record(4, column: .ready, boardID: 13, ask: 2)
        totals.record(6, column: .doing, boardID: 13, ask: 4)
        totals.record(8, column: .backlog, boardID: 12, ask: 1)

        totals.showList(ask: 3)

        #expect(totals.totals(of: 13) == [.doing: 6])
        #expect(totals.totals(of: 12).isEmpty)
    }

    @Test("a total that set out before the list shown is never kept")
    func olderTotalAfterList() {
        var totals = BoardColumnTotals()
        totals.showList(ask: 5)

        totals.record(4, column: .ready, boardID: 13, ask: 4)
        #expect(totals.totals(of: 13).isEmpty)

        totals.record(2, column: .ready, boardID: 13, ask: 6)
        #expect(totals.totals(of: 13) == [.ready: 2])
    }

    @Test("a list that set out earlier than the one shown changes nothing")
    func olderListKeepsTotals() {
        var totals = BoardColumnTotals()
        totals.showList(ask: 5)
        totals.record(2, column: .ready, boardID: 13, ask: 6)

        totals.showList(ask: 4)

        #expect(totals.totals(of: 13) == [.ready: 2])
        totals.record(3, column: .doing, boardID: 13, ask: 5)
        #expect(totals.totals(of: 13) == [.ready: 2])
    }
}
