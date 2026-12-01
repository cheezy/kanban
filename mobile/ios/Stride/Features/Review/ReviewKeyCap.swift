import SwiftUI

/// One key's cap, as on the keyboard.
struct ReviewKeyCap: View {
    let cap: String

    var body: some View {
        Text(verbatim: cap)
            .textStyle(.code)
            .foregroundStyle(ColorToken.ink.color)
            .padding(.horizontal, 6)
            .background(ColorToken.surface.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.sm))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.sm)
                    .strokeBorder(ColorToken.line.color)
            }
    }
}
