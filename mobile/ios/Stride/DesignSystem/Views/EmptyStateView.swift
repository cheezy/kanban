import SwiftUI

/// Nothing is waiting on the person, or nothing is left to show. Each screen
/// passes its own message and identifier. The message breaks a word too
/// wide for its line with a hyphen, as German's "Überprüfungen" needs at the
/// largest text in an iPad's queue column.
struct EmptyStateView: View {
    @Environment(\.locale) private var locale
    let message: LocalizedStringResource
    let identifier: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .textStyle(.largeTitle)
                .foregroundStyle(ColorToken.stDone.color)
                .accessibilityHidden(true)
            HyphenatingText(text: message.resolved(in: locale), style: .body, alignment: .center)
                .foregroundStyle(ColorToken.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}
