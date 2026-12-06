import SwiftUI

/// Back to verdicts, Previous file and Next file. Pinned under the diff side
/// by side, with Previous file as its arrow alone, a tap target wide, so the
/// two worded buttons keep their room, or stacked with Previous file in
/// words: `inline`, at the end of the scrolled diff, and in a bar too narrow
/// for the three (`DiffBarLayout`). The buttons page as the swipe on the
/// diff does, so no file is reached by a swipe alone (W2819).
struct DiffBottomBar: View {
    /// The least a tap target may measure.
    private static let tapTarget: CGFloat = 44

    @State private var width: Double?

    let canPage: Bool
    var inline = false
    let back: () -> Void
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        let stacks = DiffBarLayout(width: width, inline: inline) == .stacked
        let layout = stacks ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            DiffBackButton(title: Text(.diffBackToVerdicts), action: back)
                .accessibilityIdentifier("diff-back")
            DiffPreviousButton(title: Text(.diffPreviousFile), worded: stacks, action: previous)
                .frame(width: stacks ? nil : Self.tapTarget)
                .disabled(!canPage)
                .accessibilityIdentifier("diff-previous")
            DiffNextButton(title: Text(.diffNextFile), action: next)
                .disabled(!canPage)
                .accessibilityIdentifier("diff-next")
        }
        .modifier(PinnedBar(isPinned: !inline))
        // Zero minimums, so the width measured is the room offered, never
        // the buttons' own (W2817).
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diff-bottom-bar")
    }
}
