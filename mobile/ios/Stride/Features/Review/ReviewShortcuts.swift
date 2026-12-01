import SwiftUI

/// Which review shortcuts work now for the review `taskID`, and what each
/// does: what the shown review screen hands the ⌘ menu. While a sheet is
/// open, as Request changes with its note or New task over the app, every
/// shortcut is off (`isBlocked`), so a letter typed there is only typed.
///
/// Two are equal when their state is, whatever their `perform`: the screen
/// hands a new value, with a new `perform`, on every pass of its body, and a
/// value that never equalled the last made the focused value change on every
/// pass, which drew the screen again without end (W2818). The model that
/// made the value is part of its state, so the same task's file shown on
/// another tab, with the same keys on, still hands the menu its own
/// `perform`.
struct ReviewShortcuts: Equatable {
    /// The screen's model that made this value.
    let owner: ObjectIdentifier
    let taskID: Int
    let neighbours: ReviewNeighbours
    let canPage: Bool
    let canApprove: Bool
    let canRequestChanges: Bool
    let isBlocked: Bool
    let perform: (ReviewShortcut) -> Void

    func isEnabled(_ shortcut: ReviewShortcut) -> Bool {
        guard !isBlocked else { return false }

        return switch shortcut {
        case .next, .previous: neighbours.target(shortcut) != nil
        case .nextFile: canPage
        case .approve: canApprove
        case .requestChanges: canRequestChanges
        }
    }

    static func == (lhs: ReviewShortcuts, rhs: ReviewShortcuts) -> Bool {
        lhs.owner == rhs.owner
            && lhs.taskID == rhs.taskID
            && lhs.neighbours == rhs.neighbours
            && lhs.canPage == rhs.canPage
            && lhs.canApprove == rhs.canApprove
            && lhs.canRequestChanges == rhs.canRequestChanges
            && lhs.isBlocked == rhs.isBlocked
    }

    /// Does what `shortcut` does, when it is on.
    func run(_ shortcut: ReviewShortcut) {
        guard isEnabled(shortcut) else { return }

        perform(shortcut)
    }
}

extension FocusedValues {
    /// The shown review's shortcuts, for the ⌘ menu.
    @Entry var reviewShortcuts: ReviewShortcuts?
}
