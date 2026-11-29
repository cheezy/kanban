import SwiftUI

/// A side of the switch whose screen comes in a later version of the app.
struct AgentsLaterView: View {
    let message: LocalizedStringResource
    let identifier: String

    var body: some View {
        Text(message)
            .textStyle(.body)
            .foregroundStyle(ColorToken.ink2.color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .accessibilityIdentifier(identifier)
    }
}
