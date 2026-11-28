import SwiftUI

/// A task the server no longer has on the person's boards: it says so, and
/// offers the task's page on the web, where the person can see why.
struct TaskGoneView: View {
    let canOpenOnWeb: Bool
    let openOnWeb: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "questionmark.folder")
                .textStyle(.largeTitle)
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
            Text(.taskGone)
                .textStyle(.body)
                .foregroundStyle(ColorToken.ink2.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("task-gone")
            Button(action: openOnWeb) {
                Label { Text(.nowOpenOnWeb) } icon: { Image(systemName: "arrow.up.right.square") }
            }
            .buttonStyle(.stride)
            .disabled(!canOpenOnWeb)
            .accessibilityIdentifier("task-open-on-web")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .accessibilityElement(children: .contain)
    }
}
