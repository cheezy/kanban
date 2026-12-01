import SwiftUI

/// The iPad's Agents tab (design 5.4): the sidebar, then the list of agents,
/// targets or goals, then the target or goal picked in it; and the Review
/// tab (design TabletReview): the sidebar, the queue, then the review picked
/// in it. The list and the
/// detail sit side by side, and the sidebar comes over them from the list's
/// button, so both keep a readable width upright.
struct StatusSplitView<Sidebar: View, ListContent: View, Detail: View>: View {
    /// The columns the window's shape asks for (`ShellLayout.statusColumns(for:)`),
    /// unknown until the view first lays out. The split view is built only
    /// once it is known, so it starts from the window's shape rather than
    /// from a guess it would report back while being set up.
    @State private var shape: NavigationSplitViewVisibility?

    let listWidth: SplitColumnWidth
    let sidebar: Sidebar
    let list: ListContent
    let detail: Detail

    init(
        listWidth: SplitColumnWidth = .status,
        @ViewBuilder sidebar: () -> Sidebar,
        @ViewBuilder list: () -> ListContent,
        @ViewBuilder detail: () -> Detail
    ) {
        self.listWidth = listWidth
        self.sidebar = sidebar()
        self.list = list()
        self.detail = detail()
    }

    var body: some View {
        Group {
            if let shape {
                Columns(shape: shape, listWidth: listWidth, sidebar: sidebar, list: list, detail: detail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: NavigationSplitViewVisibility.self) { proxy in
            ShellLayout.statusColumns(for: proxy.size)
        } action: { newShape in
            shape = newShape
        }
    }

    /// The split view itself, starting at the window's shape and following
    /// it whenever the iPad turns; the sidebar's button changes the columns
    /// in between (`StatusColumnVisibility`). A fresh view, and so a fresh
    /// start, each time the Agents tab is opened.
    private struct Columns: View {
        let shape: NavigationSplitViewVisibility
        let listWidth: SplitColumnWidth
        let sidebar: Sidebar
        let list: ListContent
        let detail: Detail

        @State private var visibility: StatusColumnVisibility

        init(shape: NavigationSplitViewVisibility, listWidth: SplitColumnWidth, sidebar: Sidebar, list: ListContent, detail: Detail) {
            self.shape = shape
            self.listWidth = listWidth
            self.sidebar = sidebar
            self.list = list
            self.detail = detail
            // Only the first shape seeds the state; a later one arrives
            // through `onChange(of: shape)`, which keeps the split view.
            _visibility = State(initialValue: StatusColumnVisibility(shape: shape))
        }

        var body: some View {
            NavigationSplitView(columnVisibility: $visibility.columns) {
                sidebar
            } content: {
                // While the sidebar is not beside the list, the button that
                // brings it back is in the list's bar, so the bar shows.
                list
                    .environment(\.showsDetailBar, ShellLayout.sidebar.showsListBar(visibility.columns))
                    .navigationSplitViewColumnWidth(min: listWidth.min, ideal: listWidth.ideal, max: listWidth.max)
            } detail: {
                detail
            }
            .navigationSplitViewStyle(.balanced)
            .onChange(of: shape) { _, newShape in
                visibility.windowTook(newShape)
            }
            .onChange(of: visibility.needsShape) { _, needsShape in
                if needsShape { visibility.applyShape() }
            }
        }
    }
}
