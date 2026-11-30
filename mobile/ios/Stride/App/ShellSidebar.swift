import SwiftUI

/// The iPad's sidebar (the TabletReview artboard): the corner buttons above
/// it, the tabs with the person's boards under Boards, and Settings with the
/// person's avatar as the last row, in a group of its own.
struct ShellSidebar<Corner: View>: View {
    let content: SidebarContent
    let open: (SidebarItem) -> Void
    @ViewBuilder let corner: Corner

    init(content: SidebarContent, open: @escaping (SidebarItem) -> Void, @ViewBuilder corner: () -> Corner) {
        self.content = content
        self.open = open
        self.corner = corner()
    }

    var body: some View {
        List {
            Section {
                ForEach(content.rows) { row in
                    SidebarRowView(row: row, open: open)
                }
            }
            Section {
                SidebarRowView(row: content.settings, open: open)
            }
        }
        .safeAreaInset(edge: .top) {
            corner
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 16)
        }
        .navigationTitle(Text(.signInTitle))
    }
}
