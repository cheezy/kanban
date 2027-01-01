import Foundation
import Observation
import StrideKit

/// The Settings sheet the avatar opens (design 6.12 and 7.9): the person,
/// the two presets, the eleven push switches, quiet hours and their zone,
/// Sign out of this device, and the links to the privacy policy and to
/// deleting the account.
///
/// It reads `GET /api/me/notification_settings` and `GET /api/me`, keeps
/// both in the cache and shows the cached copies with their fetch time while
/// offline, when nothing can be changed. A change shows at once and is sent
/// in turn through `PUT /api/me/notification_settings`, one request at a
/// time, each built against the settings the server last answered; what
/// shows is the server's answer with every change still on its way applied.
/// A change the server refuses, or that fails, is dropped, so its switch
/// goes back, and a notice says why. iOS's own permission is apart from all
/// of these (`NotificationAccess`): turning notifications on changes none.
@MainActor
@Observable
final class SettingsModel {
    /// The settings the server last answered, or the cached copy.
    private(set) var stored: SettingsValues?
    /// The changes not yet answered, oldest first.
    private(set) var pending: [SettingsChange] = []
    private(set) var account: SettingsAccount?
    /// When the shown settings were fetched, for the offline banner.
    private(set) var fetchedAt: Date?
    private(set) var isOnline = true
    /// The last read failed, so what shows may be out of date.
    private(set) var lastLoadFailed = false
    private(set) var isPlanRequired = false
    private(set) var notice: SettingsNotice?
    private(set) var isSigningOut = false
    /// The Sign out confirmation shows, as the system's action sheet.
    var isConfirmingSignOut = false
    /// The Sign out confirmation shows as an alert, as it does at the
    /// accessibility text sizes: an iPad shows the action sheet as a popover
    /// 256 points wide, and at the largest German text its message ran
    /// under the answer, whose second line the window's bottom edge cut,
    /// where an alert sits in the middle of the window, scrolls its message
    /// and keeps its answers whole (W2819).
    var isConfirmingSignOutInAlert = false
    /// The Time zone list shows.
    var isPickingZone = false
    /// iOS's permission, and the row that turns it on or links to it.
    let notificationAccess: NotificationAccess

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let deviceSignOut: DeviceSignOut
    @ObservationIgnored private let deviceZone: TimeZone
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Told true as Sign out starts, and false when the Keychain refuses it,
    /// so nothing outside this sheet registers the device again meanwhile.
    @ObservationIgnored private let signingOut: (Bool) -> Void

    /// Numbers each read, so an older answer never replaces a newer one.
    @ObservationIgnored private var reads = 0
    @ObservationIgnored private var shownRead = 0
    /// Bumped by every saved change, so a read that set out before it never
    /// puts the older settings back.
    @ObservationIgnored private var saves = 0
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// Bumped by a sign-out, so an answer to a change it dropped is dropped
    /// too, even when the sign-out fails and new changes follow.
    @ObservationIgnored private var sendSession = 0
    /// The sending a sign-out dropped, which `settled()` still waits for.
    @ObservationIgnored private var dropped: Task<Void, Never>?

    init(
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        signOut: DeviceSignOut,
        notificationAccess: NotificationAccess,
        deviceZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { .now },
        signingOut: @escaping (Bool) -> Void = { _ in }
    ) {
        self.api = api
        self.cache = cache
        self.connectivity = connectivity
        deviceSignOut = signOut
        self.notificationAccess = notificationAccess
        self.deviceZone = deviceZone
        self.now = now
        self.signingOut = signingOut
    }

    // MARK: What the sheet shows

    /// The stored settings with every change on its way applied.
    var values: SettingsValues? {
        stored.map { pending.reduce($0) { $1.applied(to: $0) } }
    }

    var isOffline: Bool { !isOnline || lastLoadFailed }

    var state: SettingsScreenState {
        if isPlanRequired { return .planRequired }
        if values != nil { return .settings }
        if !isOnline { return .nothingSaved }
        return lastLoadFailed ? .failed : .loading
    }

    var offlineBanner: OfflineBannerContent? {
        guard isOffline, let fetchedAt, stored != nil else { return nil }

        return OfflineBannerContent(fetchedAt: fetchedAt)
    }

    /// Changes need the server: none while offline, signing out or on a
    /// plan without the app.
    var canChange: Bool { values != nil && !isOffline && !isPlanRequired && !isSigningOut }

    /// The preset the switches match; nil shows the Custom row.
    var chosenMode: NotifyMode? { values?.matchingMode }

    var showsCustom: Bool { values != nil && chosenMode == nil }

    /// Whether `mode`'s row carries the check: the preset the switches match.
    func isChosen(_ mode: NotifyMode) -> Bool { chosenMode == mode }

    /// Turn on notifications waits while iOS asks and while signing out. It
    /// needs no connection: iOS asks the person on the device, and the push
    /// token goes to the server once it can.
    var canTurnOnNotifications: Bool { !notificationAccess.isAsking && !isSigningOut }

    /// The zone quiet hours follow: the server's, or the device's until the
    /// server holds one.
    var zone: TimeZone {
        values?.timeZone.flatMap(TimeZone.init(identifier:)) ?? deviceZone
    }

    func zoneName(in locale: Locale) -> String {
        zone.localizedName(for: .generic, locale: locale) ?? zone.identifier
    }

    /// The quiet hours' times as the clock reads them, in their zone.
    func quietTimes(in locale: Locale) -> (start: String, end: String)? {
        guard let values else { return nil }

        return (values.quietStart.text(in: locale, zone: zone), values.quietEnd.text(in: locale, zone: zone))
    }

    /// "22:00 to 7:00, India Standard Time", under the quiet hours switch.
    func quietHoursDetail(in locale: Locale) -> String? {
        guard let times = quietTimes(in: locale) else { return nil }

        return LocalizedStringResource
            .notifyQuietHoursDetail(start: times.start, end: times.end, zone: zoneName(in: locale))
            .resolved(in: locale)
    }

    /// The web's device list, only ever on the Stride server.
    var devicesURL: URL? {
        StrideWeb.isStridePage(StrideWeb.devices) ? StrideWeb.devices : nil
    }

    /// The Account group's rows, the same in every state: they need neither
    /// the settings nor a connection to the server.
    var accountLinks: [SettingsAccountLink] { SettingsAccountLink.allCases }

    var signOutLabel: LocalizedStringResource { isSigningOut ? .settingsSigningOut : .settingsSignOut }

    var canSignOut: Bool { !isSigningOut }

    /// Settings show but cannot be changed until the device is online.
    var needsConnection: Bool { values != nil && isOffline && !isPlanRequired }

    // MARK: What the switches and pickers bind to

    /// The switches as they show; setting it sets each switch, and
    /// `change(_:)` drops those that did not move.
    var switches: PushSwitchSet {
        get { values?.switches ?? PushSwitchSet(on: []) }
        set {
            for event in PushEvent.allCases {
                set(event, isOn: newValue[event])
            }
        }
    }

    var quietHoursOn: Bool {
        get { values?.quietHoursEnabled ?? false }
        set { setQuietHours(isOn: newValue) }
    }

    var quietStartDate: Date {
        get { values.map { $0.quietStart.date(in: zone) } ?? now() }
        set { setQuietStart(newValue) }
    }

    var quietEndDate: Date {
        get { values.map { $0.quietEnd.date(in: zone) } ?? now() }
        set { setQuietEnd(newValue) }
    }

    // MARK: Loading

    /// Reads the settings and the person, and keeps both. A failure keeps
    /// what shows, or shows the cached copies when nothing does yet.
    func load() async {
        reads += 1
        let read = reads
        let savesAtStart = saves
        guard let api else { return }

        let epoch = await cache?.epoch
        async let settingsAnswer = Self.fetchSettings(using: api)
        async let meAnswer = Self.fetchMe(using: api)
        let (answer, me) = await (settingsAnswer, meAnswer)
        guard read > shownRead else { return }

        await show(me, since: epoch)
        guard read > shownRead else { return }

        switch answer {
        case .settings(let settings):
            shownRead = read
            isPlanRequired = false
            lastLoadFailed = false
            guard saves == savesAtStart else { return }

            stored = SettingsValues(settings)
            fetchedAt = now()
            await keep(settings, for: .notificationSettings, since: epoch)
        case .planRequired:
            shownRead = read
            isPlanRequired = true
        case .failed:
            lastLoadFailed = true
            await showCached(read: read)
        }
    }

    /// Follows the connection until the caller stops, reading again when it
    /// comes back.
    func observe() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    // MARK: Changes

    func choose(_ mode: NotifyMode) {
        change(.mode(mode))
    }

    func set(_ event: PushEvent, isOn: Bool) {
        change(.event(event, isOn: isOn))
    }

    func setQuietHours(isOn: Bool) {
        change(.quietHours(isOn: isOn))
    }

    func setQuietStart(_ date: Date) {
        change(.quietStart(ClockTime(date: date, in: zone)))
    }

    func setQuietEnd(_ date: Date) {
        change(.quietEnd(ClockTime(date: date, in: zone)))
    }

    func setZone(_ identifier: String) {
        change(.timeZone(identifier))
    }

    /// Opens the Time zone list, while the settings can change.
    func pickZone() {
        guard canChange else { return }

        isPickingZone = true
    }

    /// Shows the change at once and sends it after those on their way. One
    /// that would make quiet hours start when they end is refused here, as
    /// the server would refuse it.
    func change(_ change: SettingsChange) {
        guard canChange, let values else { return }

        let changed = change.applied(to: values)
        guard changed != values else { return }
        if changed.quietStart == changed.quietEnd {
            notice = .quietSameTime
            return
        }

        notice = nil
        pending.append(change)
        if sending == nil {
            sending = Task { await sendPending() }
        }
    }

    /// Waits for every change on its way, and for one a sign-out dropped,
    /// for the tests.
    func settled() async {
        await dropped?.value
        while let task = sending {
            await task.value
            guard sending != task else { return }
        }
    }

    func dismissNotice() {
        notice = nil
    }

    private func sendPending() async {
        let session = sendSession
        defer { if session == sendSession { sending = nil } }
        while let change = pending.first, let stored, let api {
            let update = change.update(from: stored, deviceZone: deviceZone)
            let epoch = await cache?.epoch
            guard session == sendSession else { return }

            let answer = await Self.send(update, using: api)
            guard session == sendSession else { return }

            pending.removeFirst()
            switch answer {
            case .saved(let settings):
                saves += 1
                self.stored = SettingsValues(settings)
                fetchedAt = now()
                await keep(settings, for: .notificationSettings, since: epoch)
            case .refused(let reason):
                notice = reason
            case .planRequired:
                isPlanRequired = true
                pending.removeAll()
            }
        }
    }

    /// Has iOS ask for its permission. It sends none of the settings, so the
    /// person's choices stay as they saved them. A second tap while iOS asks
    /// does nothing (`NotificationAccess`).
    func turnOnNotifications() async {
        guard isSigningOut == false else { return }

        await notificationAccess.turnOn()
    }

    // MARK: Signing out

    /// Asks before signing out: in an alert when `inAlert`, which the view
    /// passes at the accessibility text sizes, and otherwise in the action
    /// sheet.
    func askToSignOut(inAlert: Bool = false) {
        guard canSignOut else { return }

        if inAlert {
            isConfirmingSignOutInAlert = true
        } else {
            isConfirmingSignOut = true
        }
    }

    /// Clears the push token, revokes the device and wipes what it keeps;
    /// the cleared Keychain then takes the app to Sign in. Changes on their
    /// way are dropped, with any answer to them, so a sign-out that fails
    /// leaves only the changes made after it to send.
    func signOut() async {
        guard canSignOut else { return }

        isSigningOut = true
        isConfirmingSignOut = false
        isConfirmingSignOutInAlert = false
        dropPending()
        signingOut(true)
        let signedOut = await deviceSignOut.run(online: isOnline)
        guard signedOut == false else { return }

        isSigningOut = false
        signingOut(false)
    }

    private func dropPending() {
        sendSession += 1
        sending?.cancel()
        dropped = sending
        sending = nil
        pending.removeAll()
    }

    // MARK: Helpers

    private func show(_ me: Components.Schemas.Me?, since epoch: Cache.Epoch?) async {
        if let me {
            account = SettingsAccount(me)
            await keep(me, for: .me, since: epoch)
        } else if account == nil, let cached = try? await cache?.cached(.me) {
            account = SettingsAccount(cached.value)
        }
    }

    /// A failure says nothing about settings already shown. The check follows
    /// the cache read, since an answer may have shown them while it ran.
    private func showCached(read: Int) async {
        let cached = try? await cache?.cached(.notificationSettings)
        guard let cached, read > shownRead, stored == nil else { return }

        shownRead = read
        stored = SettingsValues(cached.value)
        fetchedAt = cached.fetchedAt
    }

    private func keep<Value>(_ value: Value, for key: CacheKey<Value>, since epoch: Cache.Epoch?) async {
        guard let cache, let epoch, isSigningOut == false else { return }

        _ = try? await cache.store(value, for: key, since: epoch)
    }

    private enum ReadAnswer: Sendable {
        case settings(Components.Schemas.NotificationSettings)
        case planRequired
        case failed
    }

    private enum SaveAnswer: Sendable {
        case saved(Components.Schemas.NotificationSettings)
        case refused(SettingsNotice)
        case planRequired
    }

    private nonisolated static func fetchSettings(using api: any StrideAPI) async -> ReadAnswer {
        do {
            switch try await api.getMyNotificationSettings() {
            case .ok(let response): return .settings(try response.body.json.data)
            case .forbidden: return .planRequired
            default: return .failed
            }
        } catch {
            return .failed
        }
    }

    private nonisolated static func fetchMe(using api: any StrideAPI) async -> Components.Schemas.Me? {
        guard case .ok(let response) = try? await api.getMe() else { return nil }

        return try? response.body.json.data
    }

    /// A 422 on a quiet-hours time or the zone says which; anything else,
    /// a failed call included, was not saved.
    private nonisolated static func send(
        _ update: Components.Schemas.NotificationSettingsUpdate,
        using api: any StrideAPI
    ) async -> SaveAnswer {
        do {
            switch try await api.updateMyNotificationSettings(body: .json(update)) {
            case .ok(let response):
                return .saved(try response.body.json.data)
            case .forbidden:
                return .planRequired
            case .unprocessableContent(let response):
                let fields = (try? response.body.json.errors.additionalProperties.keys).map(Set.init) ?? []
                if fields.contains("time_zone") { return .refused(.zoneUnknown) }
                if fields.contains("quiet_end") || fields.contains("quiet_start") { return .refused(.quietSameTime) }
                return .refused(.notSaved)
            default:
                return .refused(.notSaved)
            }
        } catch {
            return .refused(.notSaved)
        }
    }
}
