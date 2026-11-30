import SwiftUI

/// Sign out of this device: its label in `st-blocked`, or `ink-3` while it
/// is off, never faded, which would fall below 4.5:1.
struct SignOutButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SignOutButtonLabel(configuration: configuration)
    }
}

private struct SignOutButtonLabel: View {
    @Environment(\.isEnabled) private var isEnabled

    let configuration: ButtonStyleConfiguration

    var body: some View {
        configuration.label
            .textStyle(.body)
            .fontWeight(.medium)
            .foregroundStyle((isEnabled ? ColorToken.stBlocked : .ink3).color)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 16)
            .background(configuration.isPressed ? ColorToken.surfaceSunken.color : .clear)
            .contentShape(Rectangle())
    }
}
