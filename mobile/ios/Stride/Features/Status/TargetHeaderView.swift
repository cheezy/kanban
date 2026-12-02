import SwiftUI

/// The Target screen's header: the target's name, then its status pill, the
/// Archived pill for an archived target, and its dates, side by side or one
/// over the other at the accessibility sizes.
struct TargetHeaderView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let header: TargetRow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: header.name)
                .textStyle(.title)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("target-name")

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            layout {
                StatusPill(header.pill.label, tone: header.pill.tone)
                    .accessibilityIdentifier("target-status")
                if let archived = header.archivedPill {
                    StatusPill(archived.label, tone: archived.tone)
                        .accessibilityIdentifier("target-archived")
                }
                if let dates = header.dates(in: locale) {
                    Text(dates)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("target-dates")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
