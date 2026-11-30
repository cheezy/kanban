import SwiftUI

/// A switch with its name and line, and a status dot before it for an
/// event. At the accessibility sizes the switch goes under the text, which
/// beside it broke German "zurückgegeben" mid-word on an iPhone 18 Pro; the
/// switch keeps the text as its VoiceOver label (W2814).
struct SettingsSwitchRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var dotSide: CGFloat = 8
    let title: Text
    let detail: Text?
    let dot: ColorToken?
    @Binding var isOn: Bool
    let identifier: String

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    label
                        .accessibilityHidden(true)
                    toggle
                        .labelsHidden()
                }
            } else {
                toggle
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
    }

    private var toggle: some View {
        Toggle(isOn: $isOn) { label }
            .tint(Color(.strideOrange))
            .accessibilityIdentifier(identifier)
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let dot {
                Circle()
                    .fill(dot.color)
                    .frame(width: dotSide, height: dotSide)
                    .accessibilityHidden(true)
            }
            SettingsRowText(title: title, detail: detail)
        }
    }
}
