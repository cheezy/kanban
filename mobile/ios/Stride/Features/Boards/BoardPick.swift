import SwiftUI

/// Picking a Backlog card or goal to move to Ready (design 6.9, W3034):
/// whether it is picked, whether a tap can change it now, what VoiceOver
/// adds about it, and what a tap does. Equal on its state alone, as
/// `ReviewShortcuts` is (W2818): `BoardsModel.pick(for:)` makes a new
/// closure on every pass, and the closure of one card's or goal's pick
/// always acts on that same card or goal.
struct BoardPick: Equatable {
    let isSelected: Bool
    let isEnabled: Bool
    /// Read after the check's label and state, such as what picking a goal
    /// moves or why a card's check cannot change; nil reads nothing more.
    var hint: LocalizedStringResource?
    let toggle: () -> Void

    static func == (lhs: BoardPick, rhs: BoardPick) -> Bool {
        lhs.isSelected == rhs.isSelected && lhs.isEnabled == rhs.isEnabled && lhs.hint?.key == rhs.hint?.key
    }

    /// The empty circle's ring: line-input, which reaches 3:1, or the
    /// quieter line when a tap cannot change the check, such as when the
    /// selection is full.
    var ring: Color {
        isEnabled ? Color(.lineInput) : ColorToken.line.color
    }

    /// What VoiceOver adds after the check's label: the hint, or nothing.
    var hintText: Text {
        hint.map { Text($0) } ?? Text(verbatim: "")
    }

    /// The check's traits: selected while picked.
    var traits: AccessibilityTraits {
        isSelected ? .isSelected : []
    }
}
