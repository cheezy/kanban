import SwiftUI

/// The file bar's Back to verdicts, in the bar's style. It takes its text,
/// so `DiffBarLayoutTests` lays it out with any word and measures what the
/// bar draws (W3029).
struct DiffBackButton: View {
    let title: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) { title }
            .buttonStyle(.stride)
    }
}
