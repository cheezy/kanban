import SwiftUI

/// The Stride logo tile at the corner of the widget (design `.appicon`),
/// which VoiceOver skips, as the widget's name already says Stride.
struct WidgetAppIcon: View {
    @ScaledMetric(relativeTo: .subheadline) private var side = 22

    var body: some View {
        Image(.strideLogoTile)
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: DesignTokens.Radius.md))
            .accessibilityHidden(true)
    }
}
