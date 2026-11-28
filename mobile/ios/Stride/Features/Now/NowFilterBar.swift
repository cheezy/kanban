import SwiftUI

/// The Now screen's filter, each segment with its count.
struct NowFilterBar: View {
    @Binding var selection: NowFilter
    let count: (NowFilter) -> Int

    var body: some View {
        CountSegmentBar(
            items: NowFilter.allCases,
            selection: selection,
            select: { selection = $0 },
            label: \.label,
            count: count,
            identifier: "now-filter",
            labelIdentifier: "now-filter-label"
        )
    }
}
