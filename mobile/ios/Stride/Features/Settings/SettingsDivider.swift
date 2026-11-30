import SwiftUI

/// The line between two rows of a `SettingsGroup`.
struct SettingsDivider: View {
    var body: some View {
        ColorToken.line.color
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}
