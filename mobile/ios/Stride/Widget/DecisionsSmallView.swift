import SwiftUI

/// The small widget (design section 6.13): how many decisions wait, and how
/// many of them are reviews and problems. Its whole face opens Now.
///
/// A widget cannot grow, so at large text sizes the face leaves out the logo,
/// then the note, rather than cut the count off. `ViewThatFits` is safe here:
/// the audit that fails it on a screen never reads a widget.
struct DecisionsSmallView: View {
    @Environment(\.locale) private var locale

    let content: DecisionsWidgetContent

    var body: some View {
        ViewThatFits(in: .vertical) {
            face(showsIcon: true, showsNote: true)
            face(showsIcon: false, showsNote: true)
            face(showsIcon: false, showsNote: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityElement(children: .combine)
    }

    private func face(showsIcon: Bool, showsNote: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsIcon {
                WidgetAppIcon()
                Spacer(minLength: 4)
            }

            if content.showsCount, let count = content.countText(in: locale) {
                DecisionsWidgetCount(text: count, style: .largeTitle)
                heading(.widgetWaitingLabel)
            } else {
                heading(.widgetWaitingTitle)
            }

            if showsNote, let note = content.smallNote(in: locale) {
                Text(verbatim: note)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("widget-note")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ text: LocalizedStringResource) -> some View {
        Text(verbatim: text.resolved(in: locale))
            .textStyle(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(ColorToken.ink.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
#Preview("Small", traits: .fixedLayout(width: 170, height: 170)) {
    DecisionsSmallView(content: DecisionsWidgetSamples.waiting)
        .padding()
        .background(ColorToken.surface.color)
}
#endif
