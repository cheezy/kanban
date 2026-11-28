import SwiftUI

/// The design's segmented control (`.seg`), each segment with its count where
/// it has one: the Now filter and the Boards column chips. The segments stack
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

    var body: some View {
        let layout = dynamicTypeSize >= stacksFrom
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
                if let number {
                    Text(number, format: .number)
                        .textStyle(.code)
                        .foregroundStyle(ColorToken.ink3.color)
                }
            }
            // lesson-ok: the Now filter's layout; the bar stacks its counts instead (stacksFrom)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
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
