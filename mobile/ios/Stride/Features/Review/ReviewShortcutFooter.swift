import SwiftUI

/// The workspace's line of keyboard shortcuts (design TabletReview's
/// footer): each key's cap, then what it does, wrapping when the column is
/// narrow. Each pair reads as one element.
struct ReviewShortcutFooter: View {
    var body: some View {
        FlowLayout(spacing: 16) {
            ForEach(ReviewShortcutFooterItem.all) { item in
                HStack(spacing: 6) {
                    ForEach(item.caps, id: \.self) { cap in
                        ReviewKeyCap(cap: cap)
                    }
                    Text(item.title)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            ColorToken.line.color.frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-shortcuts")
    }
}

#if DEBUG
#Preview("Light") {
    ReviewShortcutFooter().preferredColorScheme(.light)
}

#Preview("Dark") {
    ReviewShortcutFooter().preferredColorScheme(.dark)
}
#endif
