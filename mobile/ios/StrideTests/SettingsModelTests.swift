import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The Settings sheet's model: the presets and the switches, quiet hours in
/// their zone, a save that fails, the offline and plan states, and Sign out
/// of this device.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SettingsModelTests {
    private nonisolated static let settingsID = Operations.UpdateMyNotificationSettings.id
    private nonisolated static let deviceID = Operations.UpdateCurrentDevice.id
    private nonisolated static let signOutID = Operations.SignOutCurrentDevice.id

    /// A model over `server`, which takes each save as the server does.
    private static func model(
        server: SettingsFixtureServer,
        heard: HeardRequests = HeardRequests(),
        unreachable: Set<String> = [],
        status: @escaping @Sendable (String) -> Int? = { _ in nil },
        replacing: [String: Data] = [:],
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        push: PushRegistration? = nil,
        authorizer: RecordingPushAuthorizing? = nil,
        store: any SignInStoring = MemorySignInStore(signedIn: true),
        deviceZone: String = "Asia/Kolkata",
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> SettingsModel {
        let api = heard.fixtures(
            replacing: replacing,
            unreachable: unreachable,
            // A replaced body wins over the server's answer, and a save the
            // test answers with another status never reaches the server.
            answering: { id in replacing[id] ?? server.answer(id) },
            status: status,
            onRequest: { id, body in
                if status(id) == nil { server.receive(id, body: body) }
            }
        ).client
        return SettingsModel(
            api: api,
            cache: cache,
            connectivity: connectivity,
            signOut: DeviceSignOut(api: api, push: push, authorizer: authorizer, cache: cache, store: store),
            notificationAccess: NotificationAccess(authorizer: authorizer),
            deviceZone: try #require(TimeZone(identifier: deviceZone), sourceLocation: sourceLocation)
        )
    }

    /// The JSON object of each body sent to `operation`, in order.
    private static func sent(
        _ operation: String,
        in heard: HeardRequests,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [[String: Any]] {
        try heard.bodies(of: operation).map { body in
            let body = try #require(body, sourceLocation: sourceLocation)
            return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any], sourceLocation: sourceLocation)
        }
    }

    /// A 422 body naming `field`, as the server refuses a save.
    private static func refusal(on field: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["errors": [field: ["is invalid"]]])
    }

    private static func date(_ hour: Int, _ minute: Int, in identifier: String) throws -> Date {
        ClockTime(hour: hour, minute: minute).date(in: try #require(TimeZone(identifier: identifier)))
    }

    // MARK: The presets and the switches

    @Test("choosing a mode presets the switches")
    func modePresets() async throws {
        let server = try SettingsFixtureServer()
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard)
        await model.load()

        model.choose(.every)
        // Shown at once, before the server answers.
        #expect(model.switches == PushSwitchSet(on: PushEvent.allCases))
        #expect(model.chosenMode == .every)
        #expect(model.isChosen(.every))
        #expect(model.isChosen(.decisions) == false)
        await model.settled()

        let every = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(every["mode"] as? String == "every")
        let switches = try #require(every["switches"] as? [String: Bool])
        #expect(switches.count == 11)
        #expect(switches.values.allSatisfy { $0 })
        #expect(model.stored?.switches == PushSwitchSet(on: PushEvent.allCases))

        model.choose(.decisions)
        await model.settled()

        #expect(model.switches == PushSwitchSet(on: PushEvent.decisions))
        #expect(model.chosenMode == .decisions)
        #expect(model.isChosen(.decisions))
        #expect(model.isChosen(.every) == false)
        #expect(PushSwitchSet(server.current.switches) == PushSwitchSet(on: PushEvent.decisions))
    }

    /// Each mode chosen over every way the server can hold the two switches
    /// it changes only when a save names them, from the other mode stored.
    private nonisolated static let chosenModes = NotifyMode.allCases.flatMap { mode in
        NamedOnlyPair.allCases.map { (chosen: mode, pair: $0) }
    }

    @Test("a mode change names the two new switches", arguments: chosenModes)
    func modeNamesTheTwo(chosen: NotifyMode, pair: NamedOnlyPair) async throws {
        let server = SettingsFixtureServer(try pair.settings(mode: chosen == .every ? .decisions : .every))
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard)
        await model.load()

        model.choose(chosen)
        await model.settled()

        let bodies = try Self.sent(Self.settingsID, in: heard)
        #expect(bodies.count == 1)
        let switches = try #require(bodies.first?["switches"] as? [String: Bool])
        #expect(switches["agent_hook_failed"] == (chosen == .every))
        #expect(switches["agent_silent"] == (chosen == .every))
        // On the server too, which would have left both as they were.
        #expect(server.current.switches.agentHookFailed == (chosen == .every))
        #expect(server.current.switches.agentSilent == (chosen == .every))
        #expect(PushSwitchSet(server.current.switches) == chosen.preset)
        #expect(model.chosenMode == chosen)
        #expect(model.showsCustom == false)
    }

    @Test(
        "choosing Every event again turns both on",
        arguments: [NamedOnlyPair.bothOff, .missing, .hookOnly, .silentOnly]
    )
    func everyEventAgain(pair: NamedOnlyPair) async throws {
        // As 1.0 leaves them: Every event stored, and the two not on.
        let server = SettingsFixtureServer(try pair.settings(mode: .every))
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard)
        await model.load()
        #expect(model.values?.mode == .every)
        #expect(model.showsCustom)
        #expect(model.isChosen(.every) == false)

        model.choose(.every)
        await model.settled()

        #expect(heard.bodies(of: Self.settingsID).count == 1)
        #expect(server.current.switches.agentHookFailed == true)
        #expect(server.current.switches.agentSilent == true)
        #expect(PushSwitchSet(server.current.switches) == NotifyMode.every.preset)
        #expect(model.isChosen(.every))
        #expect(model.showsCustom == false)
    }

    @Test("choosing the mode every switch already follows sends nothing", arguments: NotifyMode.allCases)
    func chosenModeAgain(mode: NotifyMode) async throws {
        let pair: NamedOnlyPair = mode == .every ? .bothOn : .bothOff
        let heard = HeardRequests()
        let model = try Self.model(server: SettingsFixtureServer(try pair.settings(mode: mode)), heard: heard)
        await model.load()

        model.choose(mode)
        await model.settled()

        #expect(heard.bodies(of: Self.settingsID).isEmpty)
        #expect(model.isChosen(mode))
    }

    @Test("saving another switch does not invent them", arguments: [PushEvent.mentioned, .reviewRequested, .agentWaiting])
    func anotherSwitch(event: PushEvent) async throws {
        let server = SettingsFixtureServer(try NamedOnlyPair.missing.settings(mode: .decisions))
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard)
        await model.load()
        let turned = model.switches[event] == false

        model.set(event, isOn: turned)
        await model.settled()

        let bodies = try Self.sent(Self.settingsID, in: heard)
        #expect(bodies.count == 1)
        #expect(bodies.first?["switches"] as? [String: Bool] == [event.rawValue: turned])
        #expect(server.current.switches.agentHookFailed == nil)
        #expect(server.current.switches.agentSilent == nil)
        #expect(model.switches[event] == turned)
        #expect(model.switches[.agentHookFailed] == false)
        #expect(model.switches[.agentSilent] == false)
    }

    @Test("each of the two saves on its own, from an answer without them", arguments: [PushEvent.agentHookFailed, .agentSilent])
    func oneOfTheTwo(event: PushEvent) async throws {
        let server = SettingsFixtureServer(try NamedOnlyPair.missing.settings(mode: .decisions))
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard)
        await model.load()
        #expect(model.switches[event] == false)
        #expect(model.isChosen(.decisions))

        model.set(event, isOn: true)
        #expect(model.switches[event])
        await model.settled()

        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["mode"] == nil)
        #expect(body["switches"] as? [String: Bool] == [event.rawValue: true])
        #expect(server.current.switches.agentHookFailed == (event == .agentHookFailed ? true : nil))
        #expect(server.current.switches.agentSilent == (event == .agentSilent ? true : nil))
        #expect(model.stored?.switches == PushSwitchSet(on: PushEvent.decisions + [event]))
        // One more than Decisions only, which the web reads as Custom too.
        #expect(model.showsCustom)

        model.set(event, isOn: false)
        await model.settled()
        #expect(model.isChosen(.decisions))
    }

    @Test("Every event with one of the two turned off reads as Custom", arguments: [PushEvent.agentHookFailed, .agentSilent])
    func everyWithoutOne(event: PushEvent) async throws {
        let server = SettingsFixtureServer(try NamedOnlyPair.bothOn.settings(mode: .every))
        let model = try Self.model(server: server)
        await model.load()
        #expect(model.isChosen(.every))

        model.set(event, isOn: false)
        await model.settled()

        #expect(model.showsCustom)
        #expect(model.stored?.switches[event] == false)
        #expect(server.current.mode.value2 == "every")
    }

    @Test("the two go back when their save fails", arguments: [PushEvent.agentHookFailed, .agentSilent])
    func theTwoGoBack(event: PushEvent) async throws {
        let model = try Self.model(
            server: SettingsFixtureServer(try NamedOnlyPair.missing.settings(mode: .decisions)),
            unreachable: [Self.settingsID]
        )
        await model.load()

        model.set(event, isOn: true)
        #expect(model.switches[event])
        await model.settled()

        #expect(model.switches[event] == false)
        #expect(model.notice == .notSaved)
    }

    @Test("the stand-in server leaves the two alone on a mode change that does not name them", arguments: NamedOnlyPair.allCases)
    func standInLeavesTheTwo(pair: NamedOnlyPair) throws {
        let server = SettingsFixtureServer(try pair.settings(mode: .decisions))
        let update = Components.Schemas.NotificationSettingsUpdate(mode: .every)

        server.receive(Self.settingsID, body: try JSONEncoder().encode(update))

        #expect(server.current.mode.value2 == "every")
        #expect(server.current.switches.agentWaiting)
        #expect(server.current.switches.agentHookFailed == pair.hookFailed)
        #expect(server.current.switches.agentSilent == pair.silent)
    }

    @Test("a switch can differ from its preset")
    func switchDiffers() async throws {
        let server = try SettingsFixtureServer()
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard)
        await model.load()

        // The fixture's Decisions has Mentioned on as well.
        #expect(model.values?.mode == .decisions)
        #expect(model.chosenMode == nil)
        #expect(NotifyMode.allCases.contains(where: model.isChosen) == false)
        #expect(model.showsCustom)

        model.set(.mentioned, isOn: false)
        await model.settled()
        #expect(model.chosenMode == .decisions)
        #expect(model.showsCustom == false)

        model.set(.goalCompleted, isOn: true)
        #expect(model.showsCustom)
        await model.settled()

        let last = try #require(try Self.sent(Self.settingsID, in: heard).last)
        // A switch goes alone, so the server keeps the mode.
        #expect(last["mode"] == nil)
        #expect(last["switches"] as? [String: Bool] == ["goal_completed": true])
        #expect(server.current.mode.value2 ?? server.current.mode.value1?.rawValue == "decisions")
        #expect(server.current.switches.goalCompleted)
        #expect(model.showsCustom)
    }

    @Test("setting the switches binding changes only the switch that moved")
    func switchesBinding() async throws {
        let heard = HeardRequests()
        let model = try Self.model(server: try SettingsFixtureServer(), heard: heard)
        await model.load()

        var switches = model.switches
        switches[.claimExpired] = false
        model.switches = switches
        await model.settled()

        let bodies = try Self.sent(Self.settingsID, in: heard)
        #expect(bodies.count == 1)
        #expect(bodies.first?["switches"] as? [String: Bool] == ["claim_expired": false])
    }

    // MARK: A save that fails

    @Test("a save error restores the previous value")
    func saveErrorRestores() async throws {
        let model = try Self.model(server: try SettingsFixtureServer(), unreachable: [Self.settingsID])
        await model.load()
        #expect(model.switches[.taskReviewed] == false)

        model.set(.taskReviewed, isOn: true)
        #expect(model.switches[.taskReviewed])
        await model.settled()

        #expect(model.switches[.taskReviewed] == false)
        #expect(model.notice == .notSaved)
        #expect(model.pending.isEmpty)
    }

    @Test(
        "a refused save says why",
        arguments: [("time_zone", SettingsNotice.zoneUnknown), ("quiet_end", .quietSameTime), ("mode", .notSaved)]
    )
    func refusedSave(field: String, notice: SettingsNotice) async throws {
        let model = try Self.model(
            server: try SettingsFixtureServer(),
            status: { $0 == Self.settingsID ? 422 : nil },
            replacing: [Self.settingsID: try Self.refusal(on: field)]
        )
        await model.load()

        model.setZone("Europe/Paris")
        await model.settled()

        #expect(model.notice == notice)
        #expect(model.values?.timeZone == "Europe/London")
    }

    @Test("quiet hours that start when they end are refused before they are sent")
    func sameTimeRefused() async throws {
        let heard = HeardRequests()
        let model = try Self.model(server: try SettingsFixtureServer(), heard: heard)
        await model.load()

        model.setQuietStart(try Self.date(7, 0, in: "Europe/London"))

        #expect(model.notice == .quietSameTime)
        #expect(model.values?.quietStart == ClockTime(hour: 22, minute: 0))
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
    }

    /// A model whose settings the server refuses, for the plan lacks the app.
    private static func planRequiredModel() throws -> SettingsModel {
        // The PlanRequired schema needs all three fields, or the body fails to
        // decode and reads as a plain failure.
        let plan = try JSONSerialization.data(
            withJSONObject: ["error": "plan_required", "feature": "mobile_app", "message": "Upgrade to use the app."]
        )
        return try model(
            server: try SettingsFixtureServer(),
            status: { $0 == Operations.GetMyNotificationSettings.id ? 403 : nil },
            replacing: [Operations.GetMyNotificationSettings.id: plan]
        )
    }

    @Test("a plan without the app shows the plan line and changes nothing")
    func planRequired() async throws {
        let model = try Self.planRequiredModel()
        await model.load()

        #expect(model.state == .planRequired)
        #expect(model.canChange == false)
        #expect(model.canSignOut)
    }

    // MARK: Quiet hours and their zone

    @Test("quiet hours keep their zone when the phone's changes")
    func quietHoursKeepZone() async throws {
        let server = try SettingsFixtureServer()
        let heard = HeardRequests()
        let inIndia = try Self.model(server: server, heard: heard, deviceZone: "Asia/Kolkata")
        let inNewYork = try Self.model(server: server, deviceZone: "America/New_York")
        await inIndia.load()
        await inNewYork.load()
        let locale = Locale(identifier: "en_GB")

        for model in [inIndia, inNewYork] {
            #expect(model.zone.identifier == "Europe/London")
            #expect(model.quietTimes(in: locale)?.start == "22:00")
            #expect(model.quietTimes(in: locale)?.end == "7:00")
        }

        // A time picked on the phone is read in London, not in India.
        inIndia.setQuietStart(try Self.date(23, 30, in: "Europe/London"))
        await inIndia.settled()

        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["quiet_start"] as? String == "23:30")
        #expect(body["time_zone"] == nil)
        #expect(server.current.timeZone == "Europe/London")
        #expect(inIndia.quietTimes(in: locale)?.start == "23:30")
    }

    @Test("turning quiet hours on with no zone sends the phone's")
    func quietHoursSendDeviceZone() async throws {
        let server = try SettingsFixtureServer(zone: false)
        let heard = HeardRequests()
        let model = try Self.model(server: server, heard: heard, deviceZone: "Asia/Kolkata")
        await model.load()
        model.setQuietHours(isOn: false)
        await model.settled()

        model.setQuietHours(isOn: true)
        await model.settled()

        let bodies = try Self.sent(Self.settingsID, in: heard)
        #expect(bodies.first?["time_zone"] == nil)
        #expect(bodies.last?["quiet_hours_enabled"] as? Bool == true)
        #expect(bodies.last?["time_zone"] as? String == "Asia/Kolkata")
        #expect(model.values?.timeZone == "Asia/Kolkata")
    }

    @Test("the quiet hours line names the times and the zone")
    func quietHoursDetail() async throws {
        let model = try Self.model(server: try SettingsFixtureServer())
        await model.load()

        #expect(model.quietHoursDetail(in: Locale(identifier: "en_GB")) == "22:00 to 7:00, United Kingdom Time")
    }

    @Test("the devices link opens the web's device list")
    func devicesLink() throws {
        let model = try Self.model(server: try SettingsFixtureServer())

        #expect(model.devicesURL == StrideWeb.devices)
    }

    // MARK: The account group

    /// The model has the group's two rows, each opening its page.
    private static func expectAccountGroup(of model: SettingsModel, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(model.accountLinks == [.privacyPolicy, .deleteAccount], sourceLocation: sourceLocation)
        #expect(
            model.accountLinks.map(\.url.absoluteString) == [
                "https://www.stridelikeaboss.com/privacy",
                "https://www.stridelikeaboss.com/privacy#privacy-account-deletion",
            ],
            sourceLocation: sourceLocation
        )
    }

    @Test("the account group is there before and after the settings load")
    func accountGroupLoaded() async throws {
        let model = try Self.model(server: try SettingsFixtureServer())
        try #require(model.state == .loading)
        Self.expectAccountGroup(of: model)

        await model.load()

        try #require(model.state == .settings)
        Self.expectAccountGroup(of: model)
    }

    @Test("the account group is there after a failed load")
    func accountGroupAfterFailedLoad() async throws {
        let model = try Self.model(server: try SettingsFixtureServer(), unreachable: [Operations.GetMyNotificationSettings.id])

        await model.load()

        try #require(model.state == .failed)
        Self.expectAccountGroup(of: model)
    }

    @Test("the account group is there after both reads fail")
    func accountGroupAfterBothReadsFail() async throws {
        let model = try Self.model(
            server: try SettingsFixtureServer(),
            unreachable: [Operations.GetMyNotificationSettings.id, Operations.GetMe.id]
        )

        await model.load()

        try #require(model.state == .failed)
        try #require(model.account == nil)
        Self.expectAccountGroup(of: model)
    }

    @Test("the account group is there on a plan without the app")
    func accountGroupPlanRequired() async throws {
        let model = try Self.planRequiredModel()

        await model.load()

        try #require(model.state == .planRequired)
        Self.expectAccountGroup(of: model)
    }

    @Test("the account group is there offline with nothing saved")
    func accountGroupOffline() async throws {
        let model = try Self.model(
            server: try SettingsFixtureServer(),
            unreachable: [Operations.GetMyNotificationSettings.id, Operations.GetMe.id],
            connectivity: .offline
        )
        await model.load()
        let watching = Task { await model.observe() }
        await waitUntil { model.isOnline == false }
        watching.cancel()

        try #require(model.state == .nothingSaved)
        Self.expectAccountGroup(of: model)
    }

    @Test("the account group's rows read in every language", arguments: LocalizationTests.locales.keys.sorted())
    func accountGroupText(locale: String) throws {
        let shared = try SharedStrings(LocalizationTests.locales[locale])
        let titles = SettingsAccountLink.allCases.map { $0.title.resolved(in: Locale(identifier: locale)) }

        #expect(titles == ["settings_privacy_policy", "settings_delete_account"].map { shared.strings[$0] })
    }

    // MARK: iOS's permission

    /// iOS's page for this app's notifications, not its general page.
    private static func systemSettings(sourceLocation: SourceLocation = #_sourceLocation) throws -> NotificationAccessRow {
        .systemSettings(try #require(URL(string: "app-settings:notifications"), sourceLocation: sourceLocation))
    }

    @Test("the row offers Turn on notifications while iOS was never asked")
    func rowOffersTurnOn() async throws {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let model = try Self.model(server: try SettingsFixtureServer(), authorizer: authorizer)

        await model.notificationAccess.read()

        #expect(model.notificationAccess.row == .turnOn)
        #expect(model.canTurnOnNotifications)
        // Opening Settings never asks the person, nor for a token.
        #expect(authorizer.steps == [.check])
    }

    @Test("the row links to iOS Settings once iOS has an answer, allowed or refused", arguments: [PushPermission.allowed, .refused])
    func rowLinksOnceAnswered(permission: PushPermission) async throws {
        let authorizer = RecordingPushAuthorizing(current: permission, answer: permission)
        let model = try Self.model(server: try SettingsFixtureServer(), authorizer: authorizer)
        await model.notificationAccess.read()
        #expect(model.notificationAccess.row == (try Self.systemSettings()))

        // A tap that came as the row changed asks nothing.
        await model.turnOnNotifications()

        #expect(authorizer.steps == [.check])
    }

    @Test("turning on asks iOS once and asks for the push token when it is allowed")
    func turningOnAsksOnce() async throws {
        let heard = HeardRequests()
        let push = PushRegistration(api: heard.fixtures().client, environment: .sandbox, memory: RecordingPushTokenMemory())
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed, push: push)
        let model = try Self.model(server: try SettingsFixtureServer(), push: push, authorizer: authorizer)
        await model.notificationAccess.read()

        await model.turnOnNotifications()
        await model.turnOnNotifications()

        #expect(authorizer.steps == [.check, .ask, .register])
        #expect(model.notificationAccess.row == (try Self.systemSettings()))
        // The phone is registered without a restart.
        let registration = try #require(authorizer.registrations.first)
        #expect(await registration.value)
        #expect(try Self.sent(Self.deviceID, in: heard).count == 1)
    }

    @Test("a refusal asks for no push token and the row becomes the iOS Settings link")
    func refusalLinks() async throws {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .refused)
        let model = try Self.model(server: try SettingsFixtureServer(), authorizer: authorizer)
        await model.notificationAccess.read()

        await model.turnOnNotifications()

        #expect(authorizer.steps == [.check, .ask])
        #expect(model.notificationAccess.row == (try Self.systemSettings()))
    }

    @Test("a second tap while iOS is asking does nothing")
    func secondTapWhileAsking() async throws {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        authorizer.askGate = gate
        let model = try Self.model(server: try SettingsFixtureServer(), authorizer: authorizer)
        await model.notificationAccess.read()
        defer { gate.open() }

        let asking = Task { await model.turnOnNotifications() }
        await gate.untilHeld()
        #expect(model.canTurnOnNotifications == false)
        #expect(model.notificationAccess.row == .turnOn)
        await model.turnOnNotifications()
        #expect(authorizer.steps == [.check, .ask])
        gate.open()
        await asking.value

        #expect(authorizer.steps == [.check, .ask, .register])
    }

    @Test("turning on changes no saved notification setting")
    func turningOnSavesNothing() async throws {
        let heard = HeardRequests()
        let model = try Self.model(
            server: try SettingsFixtureServer(),
            heard: heard,
            authorizer: RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        )
        await model.load()
        await model.notificationAccess.read()
        let stored = try #require(model.stored)
        let operations = heard.operations

        await model.turnOnNotifications()
        await model.settled()

        #expect(model.stored == stored)
        #expect(model.pending.isEmpty)
        #expect(heard.operations == operations)
    }

    @Test("no authorizer keeps the iOS Settings link")
    func noAuthorizerLinks() async throws {
        let model = try Self.model(server: try SettingsFixtureServer())
        #expect(model.notificationAccess.row == (try Self.systemSettings()))

        await model.notificationAccess.read()
        await model.turnOnNotifications()

        #expect(model.notificationAccess.row == (try Self.systemSettings()))
        #expect(model.notificationAccess.isAsking == false)
    }

    // MARK: Offline

    @Test("offline, the cached settings show with their time and cannot change")
    func offlineCached() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url)
        let online = try Self.model(server: try SettingsFixtureServer(), cache: cache)
        await online.load()

        let heard = HeardRequests()
        let offline = try Self.model(
            server: try SettingsFixtureServer(zone: false),
            heard: heard,
            unreachable: [Operations.GetMyNotificationSettings.id, Operations.GetMe.id],
            cache: cache
        )
        await offline.load()

        #expect(offline.state == .settings)
        #expect(offline.values?.timeZone == "Europe/London")
        #expect(offline.offlineBanner != nil)
        #expect(offline.needsConnection)
        #expect(offline.canChange == false)
        #expect(offline.account?.name == online.account?.name)
        offline.set(.mentioned, isOn: false)
        #expect(offline.pending.isEmpty)
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
    }

    @Test("offline, a copy cached from an answer without the two switches still shows, with both off")
    func olderCopyOffline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url)
        let server = SettingsFixtureServer(try NamedOnlyPair.missing.settings(mode: .every))
        let online = try Self.model(server: server, cache: cache)
        await online.load()

        let offline = try Self.model(
            server: server,
            unreachable: [Operations.GetMyNotificationSettings.id, Operations.GetMe.id],
            cache: cache
        )
        await offline.load()

        #expect(offline.state == .settings)
        #expect(offline.needsConnection)
        #expect(offline.switches[.agentWaiting])
        #expect(offline.switches[.agentHookFailed] == false)
        #expect(offline.switches[.agentSilent] == false)
        #expect(offline.showsCustom)
    }

    @Test("a first load that fails with nothing saved offers Try again")
    func loadFailed() async throws {
        let model = try Self.model(server: try SettingsFixtureServer(), unreachable: [Operations.GetMyNotificationSettings.id])
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state == .failed)
        #expect(model.canChange == false)
    }

    // MARK: Signing out

    /// The push-token clear's and the revoke's statuses: both taken, the
    /// revoke failing, and both failing.
    private nonisolated static let serverAnswers: [(clear: Int?, revoke: Int?)] = [(nil, nil), (nil, 500), (500, 500)]

    @Test("sign out revokes, stops pushes and wipes, whatever the server answers", arguments: serverAnswers)
    func signOutRevokesAndWipes(clearStatus: Int?, revokeStatus: Int?) async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url)
        let heard = HeardRequests()
        let memory = RecordingPushTokenMemory()
        let status: @Sendable (String) -> Int? = { id in
            switch id {
            case Self.deviceID: clearStatus
            case Self.signOutID: revokeStatus
            default: nil
            }
        }
        let api = heard.fixtures(status: status).client
        let push = PushRegistration(api: api, environment: .sandbox, memory: memory)
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let store = MemorySignInStore(signedIn: true)
        let model = try Self.model(
            server: try SettingsFixtureServer(),
            heard: heard,
            status: status,
            cache: cache,
            push: push,
            authorizer: authorizer,
            store: store
        )
        await model.load()
        #expect(try await cache.cached(.notificationSettings) != nil)

        model.askToSignOut()
        #expect(model.isConfirmingSignOut)
        await model.signOut()

        // The push token is cleared while the device's token still works,
        // then the device is revoked.
        let operations = heard.operations.filter { $0 == Self.deviceID || $0 == Self.signOutID }
        #expect(operations == [Self.deviceID, Self.signOutID])
        #expect(try Self.sent(Self.deviceID, in: heard).first?["push_token"] as? String == "")
        #expect(memory.cleared == 1)
        // iOS drops the token too, so a push the server still sends is not shown.
        #expect(authorizer.steps == [.unregister])
        #expect(try await cache.cached(.notificationSettings) == nil)
        #expect(try await cache.cached(.me) == nil)
        #expect(await store.clears == 1)
        #expect(model.isSigningOut)
        #expect(model.isConfirmingSignOut == false)
    }

    @Test("Sign out asks in an alert when told to and in the action sheet otherwise, and signing out closes either", arguments: [true, false])
    func asksToSignOut(inAlert: Bool) async throws {
        let model = try Self.model(server: try SettingsFixtureServer())
        await model.load()

        model.askToSignOut(inAlert: inAlert)
        #expect(model.isConfirmingSignOutInAlert == inAlert)
        #expect(model.isConfirmingSignOut != inAlert)

        await model.signOut()
        #expect(model.isConfirmingSignOutInAlert == false)
        #expect(model.isConfirmingSignOut == false)
    }

    @Test("offline, sign out skips the server and still wipes")
    func signOutOffline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url)
        let heard = HeardRequests()
        let memory = RecordingPushTokenMemory()
        let push = PushRegistration(api: heard.fixtures().client, environment: .sandbox, memory: memory)
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let store = MemorySignInStore(signedIn: true)
        let model = try Self.model(
            server: try SettingsFixtureServer(),
            heard: heard,
            cache: cache,
            connectivity: .offline,
            push: push,
            authorizer: authorizer,
            store: store
        )
        await model.load()
        let following = Task { await model.observe() }
        defer { following.cancel() }
        await waitUntil { model.isOnline == false }

        await model.signOut()

        #expect(heard.operations.contains(Self.signOutID) == false)
        #expect(heard.operations.contains(Self.deviceID) == false)
        #expect(memory.cleared == 1)
        // With the server never told, only iOS can stop the pushes.
        #expect(authorizer.steps == [.unregister])
        #expect(try await cache.cached(.notificationSettings) == nil)
        #expect(await store.clears == 1)
    }

    @Test("sign out forgets the kept review notes and their notices, offline or with a Keychain that refuses too", arguments: [
        (true, false), (false, false), (true, true),
    ])
    func signOutForgetsKeptNotes(online: Bool, keychainRefuses: Bool) async {
        let notices = RecordingReplyNotices()
        let notes = KeptReviewNotes.holding(notices: notices)
        let store: any SignInStoring = keychainRefuses ? RefusingSignInStore() : MemorySignInStore(signedIn: true)
        let signOut = DeviceSignOut(
            api: FixtureAPI().client, push: nil, authorizer: nil, cache: nil, store: store, keptNotes: notes
        )

        #expect(await signOut.run(online: online) != keychainRefuses)

        #expect(notes.take(4812) == nil)
        #expect(notices.signOuts == 1)
    }

    @Test("a sign-out that cannot clear the Keychain lets the person try again")
    func signOutKeychainRefused() async throws {
        let store = RefusingSignInStore()
        let model = try Self.model(server: try SettingsFixtureServer(), store: store)
        await model.load()

        await model.signOut()

        #expect(await store.clearAttempts == 1)
        #expect(model.isSigningOut == false)
        #expect(model.canSignOut)
    }

    @Test("a change on its way is dropped by a sign-out")
    func signOutDropsPending() async throws {
        let gate = RequestGate()
        let heard = HeardRequests()
        let server = try SettingsFixtureServer()
        let api = heard.fixtures(
            answering: { id in server.answer(id) },
            onRequest: { id, body in server.receive(id, body: body) },
            hold: { id in if id == Self.settingsID { await gate.wait() } }
        ).client
        let model = SettingsModel(
            api: api,
            signOut: DeviceSignOut(api: api, push: nil, authorizer: nil, cache: nil, store: MemorySignInStore(signedIn: true)),
            notificationAccess: NotificationAccess(authorizer: nil)
        )
        await model.load()

        defer { gate.open() }
        model.set(.mentioned, isOn: false)
        await gate.untilHeld()
        await model.signOut()
        gate.open()
        await model.settled()

        #expect(model.pending.isEmpty)
        #expect(model.stored?.switches[.mentioned] == true)
    }

    /// A sign-out the Keychain refuses while a save is on its way: the late
    /// answer to the dropped change neither removes nor overwrites the change
    /// made after it, which is sent and saved.
    @Test("a change after a refused sign-out is still sent")
    func changeAfterRefusedSignOut() async throws {
        let gate = RequestGate()
        let heard = HeardRequests()
        let server = try SettingsFixtureServer()
        let held = OSAllocatedUnfairLock(initialState: false)
        let api = heard.fixtures(
            answering: { id in server.answer(id) },
            onRequest: { id, body in server.receive(id, body: body) },
            hold: { id in
                guard id == Self.settingsID else { return }

                let first = held.withLock { wasHeld in
                    defer { wasHeld = true }
                    return wasHeld == false
                }
                if first { await gate.wait() }
            }
        ).client
        let model = SettingsModel(
            api: api,
            signOut: DeviceSignOut(api: nil, push: nil, authorizer: nil, cache: nil, store: RefusingSignInStore()),
            notificationAccess: NotificationAccess(authorizer: nil)
        )
        await model.load()
        defer { gate.open() }

        model.set(.mentioned, isOn: false)
        await gate.untilHeld()
        await model.signOut()
        #expect(model.canChange)
        model.set(.taskReviewed, isOn: true)
        gate.open()
        await model.settled()

        #expect(model.pending.isEmpty)
        #expect(model.stored?.switches[.taskReviewed] == true)
        #expect(try Self.sent(Self.settingsID, in: heard).count == 2)
    }

    /// A read held while a newer one shows a change made elsewhere: the
    /// older answer, taken before the change, never puts it back.
    @Test("an older read never replaces a newer one")
    func olderReadDropped() async throws {
        let gate = RequestGate()
        let meGate = RequestGate()
        let server = try SettingsFixtureServer()
        let readID = Operations.GetMyNotificationSettings.id
        let meID = Operations.GetMe.id
        let reads = OSAllocatedUnfairLock(initialState: [String: Int]())
        let older = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])
        let api = HeardRequests().fixtures(
            answering: { id in
                if let body = older.withLock({ $0[id] }) { return body }
                return server.answer(id)
            },
            hold: { id in
                let read = reads.withLock { counts in
                    counts[id, default: 0] += 1
                    return counts[id, default: 0]
                }
                guard read == 2 else { return }

                if id == readID { await gate.wait() }
                if id == meID { await meGate.wait() }
            }
        ).client
        let model = SettingsModel(
            api: api,
            signOut: DeviceSignOut(api: nil, push: nil, authorizer: nil, cache: nil, store: nil),
            notificationAccess: NotificationAccess(authorizer: nil)
        )
        await model.load()
        let before = try #require(server.answer(readID))
        let name = try #require(model.account?.name)
        #expect(model.stored?.switches[.mentioned] == true)
        defer {
            gate.open()
            meGate.open()
        }

        let first = Task { await model.load() }
        await gate.untilHeld()
        await meGate.untilHeld()
        server.receive(Self.settingsID, body: Data(#"{"switches":{"mentioned":false}}"#.utf8))
        await model.load()
        #expect(model.stored?.switches[.mentioned] == false)
        let renamed = try Self.me(named: "Older Name")
        older.withLock { $0 = [readID: before, meID: renamed] }
        gate.open()
        meGate.open()
        await first.value

        #expect(model.stored?.switches[.mentioned] == false)
        #expect(model.account?.name == name)
    }

    /// The fixture's `getMe` answer with the person's display name changed.
    private static func me(named name: String) throws -> Data {
        let fixture = try FixtureAPI.fixture(named: Operations.GetMe.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        var user = try #require(data["user"] as? [String: Any])
        user["display_name"] = name
        data["user"] = user
        root["data"] = data
        return try JSONSerialization.data(withJSONObject: root)
    }
}
