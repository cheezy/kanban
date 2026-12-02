import SwiftUI

/// What quiet hours hold, under the quiet hours switch in the notifications
/// prompt and in Settings: updates arrive when quiet hours end, and decisions
/// wait for one summary then (W2970). It names no time, since the server sends
/// at the end of the person's own window. It is its own text, never part of
/// the switch's label, so VoiceOver reads it after the switch. At the
/// largest text German "Aktualisierungen" is about 287 points wide (measured
/// in a drawing): a phone's 326-point line holds it, a narrower window's
/// does not, such as an iPad's 320-point Slide Over, whose line is about
/// 256, so the note breaks it with a hyphen through `HyphenatingText`.
struct QuietHoursNote: View {
    @Environment(\.locale) private var locale

    let identifier: String

    var body: some View {
        HyphenatingText(text: LocalizedStringResource.notifyQuietHoursHeld.resolved(in: locale), style: .footnote)
            .foregroundStyle(ColorToken.ink3.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .accessibilityIdentifier(identifier)
    }
}
