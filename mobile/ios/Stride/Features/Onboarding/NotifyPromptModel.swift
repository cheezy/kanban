import Foundation
import Observation
import StrideKit

/// The Turn on notifications prompt, shown once after the first sign-in
/// (design 6.2). It offers the two presets, Decisions only first, with the
/// one the server's switches match chosen, and quiet hours, read from the
/// person's settings on the server.
///
/// Turn on asks iOS for permission and, once it is given, for the device's
/// push token, which `PushRegistration` sends to the server; then it saves the
/// choices through `PUT /api/me/notification_settings`, with the device's
/// time zone only when the server holds none. A preset the person tapped is
/// sent with every switch it sets (`NotifyMode`); while they tapped none, no
/// mode and no switch is sent, so switches they set on the web stay. A
/// refused permission still saves the choices, for when the person allows
/// notifications in iOS Settings.
/// Not now saves nothing. Either answer closes the prompt for good.
@MainActor
@Observable
final class NotifyPromptModel {
    /// The preset the person tapped, nil until they tap one.
    private var chosenMode: NotifyMode?
    /// The preset the server's switches match, as Settings and the web page
    /// show it, or the mode it stored when they match neither, since the
    /// prompt has no Custom line. Decisions only until it answers.
    private var serverMode: NotifyMode = .decisions
    var quietHoursEnabled = true {
        didSet { quietHoursTouched = true }
    }
    private(set) var isSaving = false
    /// The last save failed, so the prompt stays and says so.
    private(set) var saveFailed = false

    /// The server's quiet hours, HH:MM in `zone`, until it answers the
    /// server's own defaults.
    private(set) var quietStart = "22:00"
    private(set) var quietEnd = "07:00"
    /// The zone the server holds, nil until it answers or while it has none.
    private(set) var storedZone: String?
    /// The server answered a read, so a nil `storedZone` means it holds no
    /// zone rather than that it has not said.
    @ObservationIgnored private var settingsRead = false

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let authorizer: (any PushAuthorizing)?
    @ObservationIgnored private let state: NotifyPromptState
    @ObservationIgnored private let deviceZone: TimeZone
    /// Whether the person who opened the prompt is still signed in.
    @ObservationIgnored private let isSignedIn: () -> Bool
    @ObservationIgnored private let done: () -> Void
    /// The person turned the switch, so a later answer leaves it.
    @ObservationIgnored private var quietHoursTouched = false

    init(
        api: (any StrideAPI)?,
        authorizer: (any PushAuthorizing)?,
        state: NotifyPromptState,
        deviceZone: TimeZone = .current,
        done: @escaping () -> Void = {},
        isSignedIn: @escaping () -> Bool = { true }
    ) {
        self.api = api
        self.authorizer = authorizer
        self.state = state
        self.deviceZone = deviceZone
        self.isSignedIn = isSignedIn
        self.done = done
    }

    // MARK: What the prompt shows

    let samples = NotifySample.all

    /// The preset with the check: the one tapped, or the server's until then.
    var mode: NotifyMode { chosenMode ?? serverMode }

    /// Turn on and Not now wait while a save is on its way.
    var canAnswer: Bool { isSaving == false }

    /// The zone quiet hours follow: the server's, or the device's until the
    /// server holds one, which this save then sends.
    var zone: TimeZone {
        storedZone.flatMap(TimeZone.init(identifier:)) ?? deviceZone
    }

    /// "22:00 to 7:00, United Kingdom Time": the times in `locale`'s style,
    /// as clock times in `zone`, and the zone's name.
    func quietHoursDetail(in locale: Locale) -> String {
        let name = zone.localizedName(for: .generic, locale: locale) ?? zone.identifier
        let detail = LocalizedStringResource.notifyQuietHoursDetail(
            start: clockTime(quietStart, in: locale),
            end: clockTime(quietEnd, in: locale),
            zone: name
        )
        return detail.resolved(in: locale)
    }

    /// "22:00" as the clock reads it in `locale`, such as "10:00 PM", in
    /// `zone`; the server's form is kept when it cannot be read.
    private func clockTime(_ time: String, in locale: Locale) -> String {
        ClockTime(server: time)?.text(in: locale, zone: zone) ?? time
    }

    // MARK: Answers

    /// The person tapped `mode`'s row. Tapping the checked one counts too:
    /// it asks for that preset, whatever the switches are now.
    func choose(_ mode: NotifyMode) {
        chosenMode = mode
    }

    /// Reads the person's settings, so the prompt shows their preset, quiet
    /// hours and zone. A failure leaves the defaults showing, and Turn on then
    /// reads the settings again before it saves.
    func load() async {
        guard let api, let settings = await Self.settings(using: api) else { return }

        quietStart = settings.quietStart
        quietEnd = settings.quietEnd
        storedZone = settings.timeZone
        let values = SettingsValues(settings)
        serverMode = values.matchingMode ?? values.mode
        settingsRead = true
        guard quietHoursTouched == false else { return }

        quietHoursEnabled = settings.quietHoursEnabled
        quietHoursTouched = false
    }

    /// Asks permission, asks for the token once it is given, and saves the
    /// choices. The prompt closes once they are saved. A sign-out on the way
    /// ends it there: the token and the choices belong to the session that
    /// has ended, never to the next person's, whose own prompt still waits.
    func turnOn() async {
        guard canAnswer else { return }

        isSaving = true
        saveFailed = false
        defer { isSaving = false }
        if let authorizer {
            let permission = await authorizer.requestAuthorization()
            guard isSignedIn() else { return }

            if permission == .allowed { authorizer.registerForRemoteNotifications() }
        }
        let isSaved = await save()
        guard isSignedIn() else { return }
        guard isSaved else {
            saveFailed = true
            return
        }

        state.markAnswered()
        done()
    }

    /// Closes the prompt for good, saving nothing.
    func notNow() {
        guard canAnswer else { return }

        state.markAnswered()
        done()
    }

    func dismissSaveFailed() {
        saveFailed = false
    }

    // MARK: Saving

    /// Reads the settings first when no read has answered, so the device's
    /// zone is sent only when the server holds none, never over its own.
    private func save() async -> Bool {
        guard let api else { return false }
        if settingsRead == false { await load() }
        guard settingsRead, isSignedIn() else { return false }

        let update = Components.Schemas.NotificationSettingsUpdate(
            mode: chosenMode?.payload,
            switches: chosenMode?.preset.payload,
            quietHoursEnabled: quietHoursEnabled,
            // Quiet hours are refused while the server holds no zone.
            timeZone: storedZone == nil ? deviceZone.identifier : nil
        )
        return await Self.send(update, using: api)
    }

    private nonisolated static func settings(using api: any StrideAPI) async -> Components.Schemas.NotificationSettings? {
        guard case .ok(let response) = try? await api.getMyNotificationSettings() else { return nil }

        return try? response.body.json.data
    }

    private nonisolated static func send(
        _ update: Components.Schemas.NotificationSettingsUpdate,
        using api: any StrideAPI
    ) async -> Bool {
        guard case .ok = try? await api.updateMyNotificationSettings(body: .json(update)) else { return false }

        return true
    }
}
