import SwiftUI

/// One row of the iPad's sidebar, a button that draws its own selection, as
/// the design does: stride-orange-ink on stride-orange-soft, which reaches
/// 4.5:1 in both themes. The list's own selection fills the row with the
/// tint and draws white text on it when the sidebar has focus, which fails in
/// dark, where the tint is light (W2790). A tab's count is a pill of ink on
/// surface, and VoiceOver reads it as the tab's value, as it reads a badge.
/// At the accessibility sizes a row's icon or avatar goes above its title
/// (`SidebarLabelStyle`, D491).
struct SidebarRowView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var boardIndent: CGFloat = 30

    let row: SidebarRow
    let open: (SidebarItem) -> Void

    var body: some View {
        Button {
            open(row.id)
        } label: {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle((row.isSelected ? ColorToken.strideOrangeInk : ColorToken.ink).color)
        .listRowBackground(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
                .fill(row.isSelected ? ColorToken.strideOrangeSoft.color : .clear)
                .padding(.horizontal, 10)
        )
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
        .modifier(SidebarRowAccessibility(row: row))
    }

    @ViewBuilder
    private var label: some View {
        switch row {
        case .tab(let tab, let count, _):
            // At the accessibility sizes the icon goes above the title and
            // the count under it, so the title has the row's whole width.
            let stacks = typeSize.isAccessibilitySize
            let layout = stacks
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout())
            layout {
                Label(tab.title, systemImage: tab.systemImage)
                    .labelStyle(SidebarLabelStyle(stacks: stacks))
                    .accessibilityIdentifier("sidebar-tab-title")
                if !stacks {
                    Spacer()
                }
                if count > 0 {
                    Text(count, format: .number)
                        .textStyle(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(ColorToken.ink.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(ColorToken.surface.color, in: Capsule())
                        .accessibilityHidden(true)
                        .accessibilityIdentifier("sidebar-count")
                }
            }
        case .board(_, let name, _):
            // The server's name, shown as it was sent. A plain text label
            // merges into the button, so XCUI and the audit see the row as
            // the one `sidebar-board` element.
            Text(verbatim: name)
                .textStyle(.subheadline)
                .padding(.leading, boardIndent)
        case .settings(let person):
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                AgentAvatar(person, size: .small)
                    .accessibilityHidden(true)
                Text(.shellSettings)
                    .accessibilityIdentifier("sidebar-settings-title")
            }
        }
    }
}

/// A sidebar row's value and identifier: a tab reads its count, and each
/// kind of row has an identifier of its own, which the UI tests find it by.
private struct SidebarRowAccessibility: ViewModifier {
    let row: SidebarRow

    func body(content: Content) -> some View {
        switch row {
        case .tab(_, let count, _):
            content
                .accessibilityValue(count > 0 ? Text(count, format: .number) : Text(verbatim: ""))
                .accessibilityIdentifier("sidebar-tab")
        case .board:
            content.accessibilityIdentifier("sidebar-board")
        case .settings:
            content.accessibilityIdentifier("sidebar-settings")
        }
    }
}
