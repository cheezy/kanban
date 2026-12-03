import SwiftUI

extension View {
    /// Shows the Request changes sheet `presenter` holds. The shell calls it
    /// outside the switch between the tab bar and the sidebar, so a fold keeps
    /// the sheet open (D492); a preview, which has no shell, calls it on the
    /// screen it shows.
    func requestChangesSheet(_ presenter: RequestChangesPresenter) -> some View {
        sheet(item: Bindable(presenter).sheet, content: RequestChangesSheet.init)
    }
}
