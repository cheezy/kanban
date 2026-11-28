import SwiftUI

/// What an empty section says, such as "No key files yet".
struct TaskEmptyLine: View {
    let text: LocalizedStringResource
    let identifier: String

    var body: some View {
        Text(text)
            .textStyle(.body)
            .foregroundStyle(ColorToken.ink2.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}
