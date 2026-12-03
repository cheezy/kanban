import SwiftUI

/// When quiet hours start or end, as a time picker in their zone. At the
/// accessibility sizes the picker goes under its name, which beside it
/// broke German "Beginn" mid-word on an iPhone 18 Pro (W2814). There the
/// name drawn above the picker stays a text VoiceOver reads: hidden, German
/// "Beginn" was found with no element at some scroll stops on the iPhone
/// Duo's outer display, and an accessibility representation of the picker,
/// which leaves the drawn name outside the picker's frame, still failed at
/// three stops of 117 where the visible name failed at none (W2972). The
/// picker under it takes no name of its own there, as the system's picker
/// beside its name has none: XCUI shows that one as an unnamed picker with
/// its name a text beside it. Named both ways, VoiceOver read "Starts"
/// twice at every accessibility size (W2974). The pair the two form only
/// ties them together for VoiceOver; it gives the picker no name.
struct SettingsTimeRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var names
    let title: LocalizedStringResource
    @Binding var date: Date
    let zone: TimeZone
    let identifier: String

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    label
                        .accessibilityLabeledPair(role: .label, id: identifier, in: names)
                    picker { EmptyView() }
                        .labelsHidden()
                        .accessibilityLabeledPair(role: .content, id: identifier, in: names)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                picker { label }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
    }

    private func picker(@ViewBuilder name: () -> some View) -> some View {
        DatePicker(selection: $date, displayedComponents: .hourAndMinute, label: name)
            .environment(\.timeZone, zone)
            .tint(ColorToken.strideOrangeInk.color)
            .accessibilityIdentifier(identifier)
    }

    private var label: some View {
        Text(title)
            .textStyle(.body)
            .foregroundStyle(ColorToken.ink.color)
    }
}
