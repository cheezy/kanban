import SwiftUI

/// A notice of what an action came to, with a button that closes it: a
/// confirmation on `st-done-soft`, or a problem on `st-blocked-soft`, in ink.
/// VoiceOver reads it out when it appears. An accessory, such as the review
/// screen's link to the plans (`PlansLink`), sits under the text, on the
/// notice's own fill, so a notice pinned over a scrolled screen never shows
/// the screen behind it.
struct NoticeView<Accessory: View>: View {
    @Environment(\.locale) private var locale

    let text: LocalizedStringResource
    let isProblem: Bool
    /// The accessibility identifier of the notice's text.
    let identifier: String
    let close: () -> Void
    private let accessory: Accessory

    init(
        text: LocalizedStringResource,
        isProblem: Bool,
        identifier: String,
        close: @escaping () -> Void,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.text = text
        self.isProblem = isProblem
        self.identifier = identifier
        self.close = close
        self.accessory = accessory()
    }

    var body: some View {
        // The icon and Close sit on the text's first line, however many
        // lines the text and an accessory take under it.
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isProblem ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(ink.color)
                .accessibilityHidden(true)

            // An empty accessory adds no row and no spacing. The padding
            // keeps a text taller than Close off the fill's edges; a line
            // and its padding are no taller than Close.
            VStack(alignment: .leading, spacing: 0) {
                // A German word can be wider than the line at the largest
                // text, and Geist never hyphenates by itself.
                HyphenatingText(text: text.resolved(in: locale), style: .subheadline)
                    .foregroundStyle(ColorToken.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifier)
                accessory
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: close) {
                Image(systemName: "xmark")
                    .foregroundStyle(ColorToken.ink2.color)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(.shellClose))
        }
        .padding(.leading, 12)
        .background(fill.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
        .accessibilityElement(children: .contain)
        .onAppear {
            AccessibilityNotification.Announcement(text.resolved(in: locale)).post()
        }
    }

    private var ink: ColorToken { isProblem ? .stBlocked : .stDone }
    private var fill: ColorToken { isProblem ? .stBlockedSoft : .stDoneSoft }
}

extension NoticeView where Accessory == EmptyView {
    /// A notice of its text alone.
    init(text: LocalizedStringResource, isProblem: Bool, identifier: String, close: @escaping () -> Void) {
        self.init(text: text, isProblem: isProblem, identifier: identifier, close: close) { EmptyView() }
    }
}
