import Foundation
import Observation
import StrideKit

/// The Turn on notifications prompt, shown once after the first sign-in
/// (design 6.2). It offers the two presets, Decisions only first and chosen,
/// and quiet hours, read from the person's settings on the server.
///
/// Turn on asks iOS for permission and, once it is given, for the device's
/// push token, which `PushRegistration` sends to the server; then it saves the
/// choices through `PUT /api/me/notification_settings`, with the device's
/// time zone only when the server holds none. A refused permission still
/// saves them, for when the person allows notifications in iOS Settings.
/// Not now saves nothing. Either answer closes the prompt for good.
@MainActor
@Observable
final class NotifyPromptModel {
    var mode: NotifyMode = .decisions {
        didSet { touched = true }
    }
    var quietHoursEnabled = true {
        didSet { touched = true }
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
    /// The person changed a choice, so a later answer leaves the choices.
    @ObservationIgnored private var touched = false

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

    /// Reads the person's settings, so the prompt shows their quiet hours and
    /// zone. A failure keeps the defaults, which Turn on still saves.
    func load() async {
        guard let api, let settings = await Self.settings(using: api) else { return }

        quietStart = settings.quietStart
        quietEnd = settings.quietEnd
        storedZone = settings.timeZone
        settingsRead = true
        guard touched == false else { return }

        mode = NotifyMode(stored: settings.mode.value1?.rawValue ?? settings.mode.value2 ?? "")
        quietHoursEnabled = settings.quietHoursEnabled
        touched = false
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
            mode: mode.payload,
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
