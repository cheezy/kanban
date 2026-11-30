import SwiftUI

/// The medium widget (design section 6.13): the count beside the title, and
/// the first decisions as rows, each opening what its push would open.
///
/// A widget cannot grow, so at large text sizes the face lists fewer rows
/// rather than cut the last one off. `ViewThatFits` is safe here: the audit
/// that fails it on a screen never reads a widget.
struct DecisionsMediumView: View {
    @Environment(\.locale) private var locale

    let content: DecisionsWidgetContent

    var body: some View {
        ViewThatFits(in: .vertical) {
            face(rows: content.visibleRows)
            face(rows: Array(content.visibleRows.prefix(2)))
            face(rows: Array(content.visibleRows.prefix(1)))
            face(rows: [])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func face(rows: [DecisionsWidgetRow]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            ForEach(rows) { row in
                Link(destination: row.link) {
                    VStack(spacing: 4) {
                        Rectangle()
                            .fill(ColorToken.line.color)
                            .frame(height: 1)
                            .accessibilityHidden(true)

                        DecisionsWidgetRowView(row: row)
                    }
                }
            }

            if let note = content.mediumNote(in: locale) {
                Text(verbatim: note)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("widget-note")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            WidgetAppIcon()

            Text(verbatim: LocalizedStringResource.widgetWaitingTitle.resolved(in: locale))
                .textStyle(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(ColorToken.ink.color)

            Spacer(minLength: 0)

            if content.showsCount, let count = content.countText(in: locale) {
                DecisionsWidgetCount(text: count, style: .title)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Medium", traits: .fixedLayout(width: 360, height: 170)) {
    DecisionsMediumView(content: DecisionsWidgetSamples.waiting)
        .padding()
        .background(ColorToken.surface.color)
}
#endif
