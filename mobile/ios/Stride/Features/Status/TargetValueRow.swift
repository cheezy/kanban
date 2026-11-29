import SwiftUI

/// A label and its value on one line, or the value under its label at the
/// accessibility sizes, as the design's `.kv` row: "Work done  30% · 6 of 20
/// tasks". A warning value reads semibold in `st-doing`.
struct TargetValueRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let label: LocalizedStringResource
    let value: String
    let isWarning: Bool

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        layout {
            Text(label)
                .foregroundStyle(ColorToken.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
            Text(verbatim: value)
                .monospacedDigit()
                .fontWeight(isWarning ? .semibold : .regular)
                .foregroundStyle(isWarning ? ColorToken.stDoing.color : ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textStyle(.subheadline)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
