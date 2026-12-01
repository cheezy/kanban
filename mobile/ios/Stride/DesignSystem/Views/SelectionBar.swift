import SwiftUI

/// The orange bar at the leading edge of a row picked in a list beside a
/// detail, such as the iPad review queue's selected review or the file the
/// review workspace shows. Decoration only: the row says it is selected
/// through its `.isSelected` trait.
struct SelectionBar: View {
    /// How far a row's content moves in to clear the bar: the bar's 3
    /// points and 7 of space while the row is picked, none otherwise.
    static func contentInset(isSelected: Bool) -> Double {
        isSelected ? 10 : 0
    }

    var body: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.sm)
            .fill(ColorToken.strideOrangeInk.color)
            .frame(width: 3)
            .padding(.vertical, 6)
            .accessibilityHidden(true)
    }
}
