import SwiftUI

/// One acceptance criterion on the iPad workspace's spec: a check, a cross or
/// a dash, then its text. VoiceOver reads the text with the status as the
/// value, so the icon is never the only sign.
struct ReviewCriterionRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    let line: ReviewCriterionLine

    var body: some View {
        // At the accessibility sizes the icon goes above the text, so the
        // text keeps the full width, as a verdict tile's does: beside it a
        // long German word broke mid-word.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Image(systemName: line.status.verdict.symbol)
                .bold()
                .foregroundStyle(line.status.verdict.ink.color)
            Text(verbatim: line.text)
                .textStyle(.callout)
                .foregroundStyle(ColorToken.ink2.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: line.text))
        .accessibilityValue(Text(line.statusWord))
        .accessibilityIdentifier("review-workspace-criterion")
    }
}
