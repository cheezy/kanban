import SwiftUI

/// One target's row: its name, status pill, the Archived pill for an
/// archived target and, when it opens, a chevron; its task progress; then
/// its dates and counts.
struct TargetRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: TargetRow

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            title
            ProgressBar(counts: row.progress)
            meta
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The name beside its pills, or over them at the accessibility sizes, so
    /// a long name never squeezes a pill.
    private var title: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))

        return HStack(alignment: .center, spacing: 8) {
            layout {
                Text(verbatim: row.name)
                    .textStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(ColorToken.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
                StatusPill(row.pill.label, tone: row.pill.tone)
                if let archived = row.archivedPill {
                    // No identifier: TargetsView combines the row into one
                    // element, whose label reads "Archived".
                    StatusPill(archived.label, tone: archived.tone)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.opens {
                Image(systemName: "chevron.right")
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The dates and the counts on one line, or one over the other at the
    /// accessibility sizes.
    private var meta: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return layout {
            if let dates = row.dates(in: locale) {
                Text(dates)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
                    .accessibilityIdentifier("targets-dates")
            }
            Text(verbatim: row.counts(in: locale))
                .monospacedDigit()
                .accessibilityIdentifier("targets-counts")
        }
        .textStyle(.footnote)
        .foregroundStyle(ColorToken.ink2.color)
        .fixedSize(horizontal: false, vertical: true)
    }
}
