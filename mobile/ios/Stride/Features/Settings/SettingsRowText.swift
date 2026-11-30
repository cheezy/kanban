import SwiftUI

/// A row's name in `ink` with its line in `ink-3` under it, and both in
/// `ink-3` while the row is off, as offline, never faded.
struct SettingsRowText: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: Text
    let detail: Text?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title
                .textStyle(.body)
                .foregroundStyle((isEnabled ? ColorToken.ink : .ink3).color)
            if let detail {
                detail
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
