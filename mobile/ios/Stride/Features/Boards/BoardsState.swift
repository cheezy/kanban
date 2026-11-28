import Foundation

/// What the Boards tab shows below its title.
enum BoardsState: Equatable, Sendable {
    /// The first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device to show.
    case nothingSaved
    /// The person can see no board.
    case empty
    case board
}

/// What the chosen column shows below its chips.
enum BoardColumnState: Equatable, Sendable {
    case loading
    case nothingSaved
    /// The column holds no task.
    case empty
    case cards
}
