import SwiftUI

/// The file bar's Next file, the screen's main step: its words with the
/// chevron after them (W3029).
struct DiffNextButton: View {
    let title: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                title
                Image(systemName: "chevron.right")
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.stridePrimary)
    }
}
