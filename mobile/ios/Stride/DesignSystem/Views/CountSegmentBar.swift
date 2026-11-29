import SwiftUI

/// The design's segmented control (`.seg`), each segment with its count where
/// it has one: the Now filter, the Boards column chips, the capture sheet's
/// picker, the Agents switch and the Goals filter. The segments stack
/// from `stacksFrom`, the accessibility text sizes unless a screen with more
/// segments than fit side by side at larger text asks for a smaller size.
/// Each screen passes the identifiers its UI
/// tests find a segment and its label by, and is told which segment was
/// chosen through `select`.
struct CountSegmentBar<Item: Hashable & Identifiable>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let items: [Item]
    let selection: Item
    let select: (Item) -> Void
    let label: (Item) -> LocalizedStringResource
    let count: (Item) -> Int?
    let identifier: String
    let labelIdentifier: String
    var stacksFrom: DynamicTypeSize = .accessibility1

    /// Each segment has the bar's whole width, one under another.
    private var isStacked: Bool { dynamicTypeSize >= stacksFrom }

    var body: some View {
        let layout = isStacked
            ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: 2))
        let outer = RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)

        layout {
            ForEach(items) { item in
                segment(item)
            }
        }
        .padding(2)
        .background(ColorToken.surfaceSunken.color, in: outer)
        .overlay { outer.strokeBorder(ColorToken.line.color, lineWidth: 1) }
    }

    private func segment(_ item: Item) -> some View {
        let isSelected = item == selection
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.md)
        let number = count(item)

        return Button {
            select(item)
        } label: {
            HStack(spacing: 4) {
                Text(label(item))
                    .textStyle(.footnote)
                    .fontWeight(.medium)
                    .foregroundStyle((isSelected ? ColorToken.ink : ColorToken.ink2).color)
                    // The UI tests' audit filter finds the label by this.
                    .accessibilityIdentifier(labelIdentifier)
                    // A stacked segment's label wraps rather than shrinking:
                    // German "Keine Zielvorgabe" and its count overran an
                    // iPhone 18 Pro's width at the largest text (W2810).
                    .fixedSize(horizontal: false, vertical: isStacked)
                if let number {
                    Text(number, format: .number)
                        .textStyle(.code)
                        .foregroundStyle(ColorToken.ink3.color)
                }
            }
            // lesson-ok: side by side the labels keep to one line and the bar stacks from stacksFrom instead
            .lineLimit(isStacked ? nil : 1)
            .minimumScaleFactor(isStacked ? 1 : 0.8)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if isSelected {
                    shape.fill(ColorToken.surface.color)
                        .shadow(color: ColorToken.ink.color.opacity(0.08), radius: 1, y: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label(item)))
        .accessibilityValue(number.map { Text($0, format: .number) } ?? Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }
}
