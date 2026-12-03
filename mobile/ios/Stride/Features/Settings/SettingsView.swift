import StrideKit
import SwiftUI

/// The Settings sheet the avatar opens (design 6.12 and 7.9, the
/// Settings artboard): the person, Notify me, the eight switches, quiet
/// hours, this device and Sign out. Close and the title sit in the sheet's
/// content, not a navigation bar, as on the other sheets.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: SettingsModel

    init(model: SettingsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topRow
                if let account = model.account {
                    SettingsAccountRow(account: account)
                }
                if let banner = model.offlineBanner {
                    OfflineBanner(content: banner)
                }
                if model.needsConnection {
                    Text(.settingsNeedsConnection)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("settings-needs-connection")
                }
                if let notice = model.notice {
                    NoticeView(text: notice.message, isProblem: true, identifier: "settings-notice") {
                        model.dismissNotice()
                    }
                }
                content
                SettingsDeviceSection(
                    account: model.account,
                    signOutLabel: model.signOutLabel,
                    canSignOut: model.canSignOut,
                    devicesURL: model.devicesURL,
                    askToSignOut: model.askToSignOut
                )
                Text(.settingsFollowsIos)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("settings-foot")
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .background(ColorToken.bg.color)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.isSigningOut)
        .confirmationDialog(
            Text(.settingsSignOutTitle),
            isPresented: $model.isConfirmingSignOut,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task { await model.signOut() }
            } label: {
                Text(.settingsSignOutConfirm)
            }
            Button(role: .cancel) {} label: { Text(.settingsCancel) }
        } message: {
            Text(.settingsSignOutMessage)
        }
        .sheet(isPresented: $model.isPickingZone) {
            TimeZonePicker(selected: model.values?.timeZone, search: TimeZoneSearch(), choose: model.setZone)
        }
        .task { await model.load() }
        .task { await model.observe() }
    }

    // MARK: The top row

    /// Close and the title in a row, or stacked at the accessibility sizes,
    /// as on New task (W2800).
    @ViewBuilder
    private var topRow: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                heading
                closeButton
            }
        } else {
            ZStack {
                heading
                closeButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var heading: some View {
        Text(.shellSettings)
            .textStyle(.headline)
            .foregroundStyle(ColorToken.ink.color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("sheet-title")
    }

    private var closeButton: some View {
        Button { dismiss() } label: { Text(.shellClose) }
            .buttonStyle(NavButtonStyle())
            .disabled(model.isSigningOut)
            .accessibilityIdentifier("settings-close")
    }

    // MARK: What shows below the person

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .settingsLoading, cardHeight: 120, identifier: "settings-loading")
        case .failed:
            VStack(alignment: .leading, spacing: 12) {
                Text(.settingsLoadFailed)
                    .textStyle(.body)
                    .foregroundStyle(ColorToken.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-failed")
                Button { Task { await model.load() } } label: { Text(.settingsRetry) }
                    .buttonStyle(StrideButtonStyle(isPrimary: false))
                    .accessibilityIdentifier("settings-retry")
            }
        case .nothingSaved:
            NothingSavedView(message: .settingsOfflineNothing, identifier: "settings-nothing-saved")
        case .planRequired:
            Text(.settingsPlanRequired)
                .textStyle(.body)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings-plan-required")
        case .settings:
            notifications
        }
    }

    @ViewBuilder
    private var notifications: some View {
        SettingsGroup(.settingsNotifyMe, identifier: "settings-notify-me") {
            ForEach(Array(NotifyMode.allCases.enumerated()), id: \.offset) { index, mode in
                if index > 0 { SettingsDivider() }
                SettingsModeRow(title: mode.title.resolved(in: locale), detail: mode.detail.resolved(in: locale), isSelected: model.isChosen(mode)) {
                    model.choose(mode)
                }
            }
            if model.showsCustom {
                SettingsDivider()
                SettingsModeRow(title: LocalizedStringResource.settingsCustom.resolved(in: locale), detail: LocalizedStringResource.settingsCustomDetail.resolved(in: locale), isSelected: true, choose: nil)
            }
        }
        .disabled(!model.canChange)

        eventGroup(.settingsDecisions, events: PushEvent.decisions, identifier: "settings-decisions")
        eventGroup(.settingsUpdates, events: PushEvent.updates, identifier: "settings-updates")
        quietHours
    }

    private func eventGroup(_ heading: LocalizedStringResource, events: [PushEvent], identifier: String) -> some View {
        SettingsGroup(heading, identifier: identifier) {
            ForEach(Array(events.enumerated()), id: \.offset) { index, event in
                if index > 0 { SettingsDivider() }
                SettingsSwitchRow(
                    title: event.title.resolved(in: locale),
                    detail: event.detail.resolved(in: locale),
                    dot: event.dot,
                    isOn: $model.switches[dynamicMember: \.[event]],
                    identifier: "settings-switch-\(event.rawValue)"
                )
            }
        }
        .disabled(!model.canChange)
    }

    private var quietHours: some View {
        SettingsGroup(identifier: "settings-quiet-hours") {
            SettingsSwitchRow(
                title: LocalizedStringResource.notifyQuietHours.resolved(in: locale),
                detail: model.quietHoursDetail(in: locale),
                dot: nil,
                isOn: $model.quietHoursOn,
                identifier: "settings-quiet-switch"
            )
            .disabled(!model.canChange)
            QuietHoursNote(identifier: "settings-quiet-held")
            if model.quietHoursOn {
                SettingsDivider()
                SettingsTimeRow(
                    title: .settingsQuietStarts,
                    date: $model.quietStartDate,
                    zone: model.zone,
                    identifier: "settings-quiet-start"
                )
                .disabled(!model.canChange)
                SettingsDivider()
                SettingsTimeRow(
                    title: .settingsQuietEnds,
                    date: $model.quietEndDate,
                    zone: model.zone,
                    identifier: "settings-quiet-end"
                )
                .disabled(!model.canChange)
                SettingsDivider()
                SettingsZoneRow(zoneName: model.zoneName(in: locale), open: model.pickZone)
                    .disabled(!model.canChange)
            }
            if let url = model.systemSettingsURL {
                SettingsDivider()
                SettingsLinkRow(title: .settingsSystemSounds, url: url, identifier: "settings-system-sounds")
            }
        }
    }
}

#if DEBUG
#Preview("Light") {
    SettingsView(model: SettingsModel(api: FixtureAPI().client, signOut: DeviceSignOut(api: nil, push: nil, authorizer: nil, cache: nil, store: MemorySignInStore())))
        .preferredColorScheme(.light)
}

#Preview("Dark, German") {
    SettingsView(model: SettingsModel(api: FixtureAPI().client, signOut: DeviceSignOut(api: nil, push: nil, authorizer: nil, cache: nil, store: MemorySignInStore())))
        .environment(\.locale, Locale(identifier: "de"))
        .preferredColorScheme(.dark)
}
#endif
