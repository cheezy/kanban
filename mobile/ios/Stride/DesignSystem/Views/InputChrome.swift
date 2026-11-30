import SwiftUI

extension View {
    /// The design's `.input`: surface, a 3:1 `line-input` border, radius 10,
    /// for every text field (New task's title, the Time zone search).
    func inputChrome() -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
        return background(ColorToken.surface.color, in: shape)
            .overlay { shape.strokeBorder(Color(.lineInput), lineWidth: 1) }
    }
}
