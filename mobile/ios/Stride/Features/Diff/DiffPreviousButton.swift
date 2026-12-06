import SwiftUI

/// The file bar's Previous file: its arrow, with its words beside it when
/// `worded`, as the stacked bar shows it. The words stay the button's name
/// either way (W3029).
struct DiffPreviousButton: View {
    let title: Text
    let worded: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let label = Label { title } icon: { Image(systemName: "chevron.left") }
            if worded {
                label.labelStyle(.titleAndIcon)
            } else {
                label.labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.stride)
    }
}
