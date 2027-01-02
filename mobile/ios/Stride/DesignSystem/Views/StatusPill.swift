import SwiftUI

/// A short state in words on its soft status colour, such as a target's
/// "At risk". The text says the state, so nothing rests on the colour alone.
/// A signal light draws a `shape` of its own before its word, and a pill
/// that `hyphenates` breaks a word wider than the pill with a hyphen, and has
/// the 1.1 design's wider sides at the accessibility sizes.
struct StatusPill: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .footnote) private var shapeSide = 9

    let label: LocalizedStringResource
    let tone: StatusTone
    let shape: SignalShape?
    let hyphenates: Bool

    init(_ label: LocalizedStringResource, tone: StatusTone, shape: SignalShape? = nil, hyphenates: Bool = false) {
        self.label = label
        self.tone = tone
        self.shape = shape
        self.hyphenates = hyphenates
    }

    init(_ status: TargetStatus) {
        self.init(status.label, tone: status.tone)
    }

    var body: some View {
        HStack(spacing: dynamicTypeSize.isAccessibilitySize ? 10 : 5) {
            if let shape {
                shape
                    .fill(style: FillStyle(eoFill: true))
                    .frame(width: shapeSide, height: shapeSide)
                    .accessibilityHidden(true)
            }
            word
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tone.ink.color)
        .pillChrome(fill: tone.fill.color, isRoomy: hyphenates)
    }

    /// The design's pill is 11.5 points at weight 600; footnote is the
    /// nearest token style, made semibold.
    @ViewBuilder
    private var word: some View {
        let text = label.resolved(in: locale)

        if hyphenates {
            HyphenatingText(text: text, style: .footnote, fillsWidth: false, weight: .semibold)
        } else {
            Text(verbatim: text)
                .textStyle(.footnote)
                .fontWeight(.semibold)
        }
    }
}

#if DEBUG
#Preview("Light") {
    SharedViewSamples.statuses.preview
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    SharedViewSamples.statuses.preview
        .preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    SharedViewSamples.statuses.preview
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}
#endif
