import SwiftUI

/// The prompt's group of choices (`.group`): the two presets as rows with a
/// check on the chosen one, and quiet hours as a switch, with its times and
/// zone under it and, below the switch, what quiet hours hold
/// (`QuietHoursNote`, W2970). A preset's name and note break a word too
/// wide for its line with a hyphen (`HyphenatingText`, D489), and so does
/// the quiet hours line, whose German zone broke mid-word (D487).
struct NotifyChoices: View {
    @Environment(\.locale) private var locale
    /// The preset with the check.
    let mode: NotifyMode
    @Binding var quietHoursEnabled: Bool
    /// "22:00 to 7:00, United Kingdom Time".
    let quietHoursDetail: String
    let isEnabled: Bool
    /// The person tapped a preset, the checked one too.
    let choose: (NotifyMode) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(NotifyMode.allCases, id: \.self) { choice in
                modeRow(choice)
                divider
            }

            Toggle(isOn: $quietHoursEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(.notifyQuietHours)
                        .textStyle(.body)
                        .foregroundStyle(ColorToken.ink.color)
                    HyphenatingText(text: quietHoursDetail, style: .footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                        .accessibilityIdentifier("notify-quiet-detail")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Color(.strideOrange))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .accessibilityIdentifier("notify-quiet-hours")

            QuietHoursNote(identifier: "notify-quiet-held")
        }
        .disabled(isEnabled == false)
        .background(ColorToken.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(ColorToken.line.color, lineWidth: 1) }
    }

    private func modeRow(_ choice: NotifyMode) -> some View {
        let isSelected = choice == mode

        return Button {
            choose(choice)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(ColorToken.strideOrangeInk.color)
                    .frame(width: 22, height: 22)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HyphenatingText(text: choice.title.resolved(in: locale), style: .body)
                        .foregroundStyle(ColorToken.ink.color)
                    HyphenatingText(text: choice.detail.resolved(in: locale), style: .footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("notify-mode")
    }

    private var divider: some View {
        ColorToken.line.color
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}
