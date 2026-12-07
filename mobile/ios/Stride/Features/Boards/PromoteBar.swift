import SwiftUI

/// The bar under a board's Backlog while cards or goals are picked (design
/// 6.9, its `.actionbar`): the Review them before Done switch, Clear, and
/// Move N to Ready, which waits for a connection. The board's model decides
/// when Move can be tapped. Pinned under the cards, or, `inline` at the
/// accessibility sizes, stacked at the end of them.
struct PromoteBar: View {
    @Binding var needsReview: Bool
    /// How many cards and goals are picked; a goal counts once, however many
    /// tasks it moves (W3034).
    let count: Int
    let isPromoting: Bool
    let canMove: Bool
    let isOffline: Bool
    var inline = false
    let clear: () -> Void
    let move: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $needsReview) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(.boardsPromoteReview)
                        .textStyle(.subheadline)
                        .foregroundStyle(ColorToken.ink.color)
                    Text(.boardsPromoteReviewDetail)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .tint(Color(.strideOrange))
            .disabled(isPromoting)
            .accessibilityIdentifier("board-promote-review")

            if isOffline {
                Text(.boardsPromoteOffline)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("board-promote-offline")
            }

            // Side by side, or stacked inline, where two half-width buttons
            // would break their words.
            let layout = inline ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button(action: clear) {
                    Text(.boardsPromoteClear)
                }
                .buttonStyle(.stride)
                .disabled(isPromoting)
                .accessibilityIdentifier("board-promote-clear")

                Button(action: move) {
                    Text(.boardsPromoteMove(count: count))
                }
                .buttonStyle(.stridePrimary)
                .disabled(!canMove)
                .accessibilityIdentifier("board-promote-move")
            }
        }
        .modifier(PinnedBar(isPinned: !inline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board-promote-bar")
    }
}
