import SwiftUI

/// The Time zone list quiet hours follow, with a search; choosing a zone
/// saves it and closes the list.
struct TimeZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var query = ""

    let selected: String?
    let search: TimeZoneSearch
    let choose: (String) -> Void

    var body: some View {
        let choices = search.choices(matching: query, in: locale)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button { dismiss() } label: { Text(.settingsCancel) }
                    .buttonStyle(NavButtonStyle())
                    .accessibilityIdentifier("zone-cancel")
                Spacer(minLength: 0)
            }
            Text(.settingsTimeZone)
                .textStyle(.title)
                .foregroundStyle(ColorToken.ink.color)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("zone-title")
            TextField(text: $query) { Text(.settingsTimeZoneSearch) }
                .textStyle(.body)
                .foregroundStyle(ColorToken.ink.color)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .inputChrome()
                .accessibilityIdentifier("zone-search")

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if choices.isEmpty {
                        Text(LocalizedStringResource.settingsTimeZoneNone(query: query))
                            .textStyle(.body)
                            .foregroundStyle(ColorToken.ink2.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 12)
                            .accessibilityIdentifier("zone-none")
                    }
                    ForEach(choices) { choice in
                        SettingsModeRow(
                            // The zone's names are the system's, not catalog keys.
                            title: Text(verbatim: choice.city),
                            detail: Text(verbatim: choice.name),
                            isSelected: choice.id == selected
                        ) {
                            choose(choice.id)
                            dismiss()
                        }
                        .accessibilityIdentifier("zone-row")
                        SettingsDivider()
                    }
                }
            }
        }
        .padding(16)
        .background(ColorToken.bg.color)
        .presentationDragIndicator(.visible)
    }
}
