import SwiftUI

/// When quiet hours start or end, as a time picker in their zone. At the
/// accessibility sizes the picker goes under its name, which beside it
/// broke German "Beginn" mid-word on an iPhone 18 Pro; the picker keeps the
/// name as its VoiceOver label (W2814). There the name drawn above the
/// picker stays a text VoiceOver reads: hidden, German "Beginn" was found
/// with no element at some scroll stops on the iPhone Duo's outer display,
/// and an accessibility representation of the picker, which leaves the
/// drawn name outside the picker's frame, still failed at three stops of
/// 117 where the visible name failed at none (W2972).
struct SettingsTimeRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: LocalizedStringResource
    @Binding var date: Date
    let zone: TimeZone
    let identifier: String

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    label
                    picker
                        .labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                picker
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
    }

    private var picker: some View {
        DatePicker(selection: $date, displayedComponents: .hourAndMinute) { label }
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
