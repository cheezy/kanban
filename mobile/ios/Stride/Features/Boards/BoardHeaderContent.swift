import Foundation
import StrideKit

/// What the Boards header shows of the chosen board: its initials, its name,
/// "1 agent idle · Ready is empty", whether the person can only read it, and
/// each column's count for the chips.
struct BoardHeaderContent: Equatable, Sendable {
    let boardID: Int
    let name: String
    let idleAgents: Int
    let isReadOnly: Bool
    /// Each column's count: the total its own page brought where one is
    /// newer than the board list, else the list's count (D496).
    let counts: [BoardColumn: Int]

    init(_ board: Components.Schemas.MeBoard, totals: [BoardColumn: Int] = [:]) {
        boardID = board.id
        name = board.name
        idleAgents = board.idleAgents
        isReadOnly = board.access.value1 == .readOnly
        counts = Dictionary(uniqueKeysWithValues: BoardColumn.allCases.map { column in
            (column, totals[column] ?? column.count(in: board.counts))
        })
    }

    /// The board's initials for its badge: the first letters of its first two
    /// words, or the first two letters of a one-word name, as "SA" for Sales.
    var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace)
        let letters = words.count > 1 ? words.prefix(2).compactMap(\.first).map(String.init).joined() : String(name.prefix(2))
        return letters.uppercased()
    }

    /// How many tasks a column holds; Done shows none on its chip.
    func count(of column: BoardColumn) -> Int? {
        column == .done ? nil : counts[column]
    }

    /// How many tasks wait in Ready, for the header's status.
    private var readyCount: Int { counts[.ready] ?? 0 }

    /// "1 agent idle · Ready is empty", or "· 3 tasks in Ready".
    func status(in locale: Locale) -> String {
        let idle = LocalizedStringResource.boardsIdleAgents(count: idleAgents).resolved(in: locale)
        let ready: LocalizedStringResource = readyCount > 0 ? .boardsReadyCount(count: readyCount) : .boardsReadyEmpty
        return LocalizedStringResource.boardsStatus(idle: idle, ready: ready.resolved(in: locale)).resolved(in: locale)
    }

    /// What VoiceOver reads after the board's name: its status and, for a
    /// board the person can only read, the Read-only that its pill shows.
    /// The two are listed in the locale's own way, such as "… and
    /// Read-only" or "… und Nur lesen".
    func reading(in locale: Locale) -> String {
        let status = status(in: locale)
        guard isReadOnly else { return status }

        return [status, LocalizedStringResource.boardsReadOnly.resolved(in: locale)]
            .formatted(.list(type: .and, width: .narrow).locale(locale))
    }
}
