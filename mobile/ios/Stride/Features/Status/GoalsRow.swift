import Foundation
import StrideKit
import SwiftUI

/// One goal on the Goals list: the Target screen's goal row, which has the
/// identifier, title, progress, note and board, plus the goal's target, or
/// "No target" when it has none. It opens the goal's Goal status screen.
struct GoalsRow: Identifiable, Hashable, Sendable {
    let goal: TargetGoalRow
    /// The target's name, or nil when the goal has none or its target is
    /// archived, as the server says.
    let target: String?

    init(_ goal: Components.Schemas.MeGoal) {
        self.goal = TargetGoalRow(goal)
        target = goal.target?.name
    }

    var id: Int { goal.id }

    var route: AppRoute { goal.route }

    /// The target's name, or "No target".
    func targetText(in locale: Locale) -> String {
        target ?? LocalizedStringResource.goalsNoTarget.resolved(in: locale)
    }

    /// The design draws a target's name in `ink-3` and "No target" in
    /// `ink-2`, so a goal outside every target stands out.
    var targetInk: ColorToken { target == nil ? .ink2 : .ink3 }

    /// "Mobile · 1.0 launch" or "Mobile · No target", the board in `ink-3`
    /// and the target in its own ink, as the row's last line shows it.
    func place(in locale: Locale) -> AttributedString {
        var board = AttributedString(goal.board + " · ")
        board.foregroundColor = ColorToken.ink3.color
        var target = AttributedString(targetText(in: locale))
        target.foregroundColor = targetInk.color
        return board + target
    }
}
