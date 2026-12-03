import SwiftUI

/// A switch with its name and line, and a status dot before it for an
/// event. At the accessibility sizes the switch goes under the text, which
/// beside it broke German "zurückgegeben" mid-word on an iPhone 18 Pro; the
/// switch keeps the text as its VoiceOver label (W2814). There the whole
/// row is the switch to VoiceOver, so the text drawn above the switch lies
/// inside an element that reads it: with the text hidden and only the
/// switch's frame, the audit found text with no element at 34 of 117 scroll
/// stops through German Settings on the iPhone Duo's outer display, and at
/// none of them with the row as the switch (W2972).
struct SettingsSwitchRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var dotSide: CGFloat = 8
    let title: String
    let detail: String?
    let dot: ColorToken?
    @Binding var isOn: Bool
    let identifier: String

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    label
                    Toggle(isOn: $isOn) { label }
                        .tint(Color(.strideOrange))
                        .labelsHidden()
                }
                .accessibilityRepresentation {
                    Toggle(isOn: $isOn) { label }
                }
                .accessibilityIdentifier(identifier)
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

    /// At the accessibility sizes the dot goes above the text, so the text
    /// has the row's whole width: beside the dot, German "zurückgegeben"
    /// still broke mid-word on the iPhone Duo's outer display, whose tab
    /// column leaves the sheet narrower than an iPhone's (W2972).
    private var labelLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
    }

    private var label: some View {
        labelLayout {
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
