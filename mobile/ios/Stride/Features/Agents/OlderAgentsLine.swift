import SwiftUI

/// The line at the end of Working now that opens and closes the list of idle
/// agents not seen for a while: a chevron and its words, the whole width of
/// the card to tap. VoiceOver reads it as a button that says whether the list
/// is open.
struct OlderAgentsLine: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let older: OlderAgents
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: dynamicTypeSize.isAccessibilitySize ? 12 : 8) {
                // The wider of the two chevrons keeps its room in both, so
                // the words stay in place as the list opens.
                Image(systemName: OlderAgents.chevron(isOpen: true))
                    .hidden()
                    .overlay { Image(systemName: OlderAgents.chevron(isOpen: isOpen)) }
                    .textStyle(.footnote)
                    .accessibilityHidden(true)
                HyphenatingText(text: older.line.resolved(in: locale), style: .footnote, weight: .medium)
            }
            .foregroundStyle(ColorToken.ink2.color)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(older.line))
        .accessibilityValue(Text(OlderAgents.value(isOpen: isOpen)))
        .accessibilityIdentifier("agents-older")
    }
}
