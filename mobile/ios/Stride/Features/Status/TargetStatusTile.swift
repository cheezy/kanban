import SwiftUI

/// One of the Targets header's tiles: how many targets are in a status, in
/// the status's ink on its soft colour, over the status's name. VoiceOver
/// reads both, such as "1 At-risk".
struct TargetStatusTile: View {
    let tile: TargetStatusCount

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The design's count is 20 points semibold; title is the nearest
            // token style.
            Text(tile.count, format: .number)
                .textStyle(.title)
                .monospacedDigit()
                .foregroundStyle(tile.status.tone.ink.color)
            Text(tile.status.label)
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(tile.status.tone.fill.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("targets-tile")
    }
}
