import Foundation

/// The totals the boards' column pages brought, which the chips show in
/// place of the board list's counts (D496). List and column requests share
/// one numbering, and each total keeps the number its request set out with:
/// a total wins over the list's count when its request set out later, a list
/// shown drops every total that set out before it, one that set out earlier
/// changes nothing, and a total that set out before the list shown is never
/// kept.
struct BoardColumnTotals: Equatable, Sendable {
    private struct Total: Equatable, Sendable {
        let count: Int
        let ask: Int
    }

    private var totals: [Int: [BoardColumn: Total]] = [:]
    /// The number the shown list set out with.
    private var listAsk = 0

    /// Keeps `count` as `column`'s total on `boardID`, from a request that
    /// set out as number `ask`, unless the list or that column already has a
    /// newer answer.
    mutating func record(_ count: Int, column: BoardColumn, boardID: Int, ask: Int) {
        guard ask > listAsk, totals[boardID]?[column].map({ $0.ask < ask }) ?? true else { return }

        totals[boardID, default: [:]][column] = Total(count: count, ask: ask)
    }

    /// A list that set out as number `ask` was shown: its counts replace
    /// every total that set out before it.
    mutating func showList(ask: Int) {
        listAsk = max(listAsk, ask)
        totals = totals.compactMapValues { columns in
            let newer = columns.filter { $0.value.ask > listAsk }
            return newer.isEmpty ? nil : newer
        }
    }

    /// The totals kept for `boardID`'s columns.
    func totals(of boardID: Int) -> [BoardColumn: Int] {
        totals[boardID, default: [:]].mapValues(\.count)
    }
}
