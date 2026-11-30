import SwiftUI

/// When quiet hours start or end, as a time picker in their zone. At the
/// accessibility sizes the picker goes under its name, which beside it
/// broke German "Beginn" mid-word on an iPhone 18 Pro; the picker keeps the
/// name as its VoiceOver label (W2814).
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
                        .accessibilityHidden(true)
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
