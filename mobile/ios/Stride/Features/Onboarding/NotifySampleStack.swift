import SwiftUI

/// The three example notifications on a sunken panel (`.os-card`), each a
/// little narrower than the one above, as a stack of notifications reads on
/// the lock screen. VoiceOver names the panel as examples and reads each.
struct NotifySampleStack: View {
    let samples: [NotifySample]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(samples) { sample in
                NotifySampleCard(sample: sample)
                    .padding(.horizontal, sample.inset)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(ColorToken.surfaceSunken.color, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(.notifySamplesLabel))
        .accessibilityIdentifier("notify-samples")
    }
}

/// One example notification: the app's tile, its title, "now" on the newest
/// and its line under the title.
private struct NotifySampleCard: View {
    let sample: NotifySample

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20)

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(.strideLogoTile)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
                    .accessibilityHidden(true)

                Text(sample.title)
                    .textStyle(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(ColorToken.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if sample.isNewest {
                    Text(.notifySampleNow)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                }
            }

            if let body = sample.body {
                Text(body)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 30)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The shadow is on the surface alone, so no text sits on it (W2793).
        .background {
            shape
                .fill(ColorToken.surface.color)
                .shadow(color: ColorToken.ink.color.opacity(0.06), radius: 2, y: 1)
        }
        .overlay { shape.strokeBorder(ColorToken.line.color, lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notify-sample")
    }
}
