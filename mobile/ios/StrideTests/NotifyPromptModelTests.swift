import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// The Turn on notifications prompt: its default choices, quiet hours in
/// the right zone, what Turn on asks and sends, and that it shows once.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotifyPromptModelTests {
    private nonisolated static let settingsID = Operations.UpdateMyNotificationSettings.id
    private nonisolated static let deviceID = Operations.UpdateCurrentDevice.id

    /// The `getMyNotificationSettings` fixture with `zone` as its time zone,
    /// null when nil, and `mode` as its mode.
    private static func settings(zone: String?, mode: String = "decisions") throws -> [String: Data] {
        let fixture = try FixtureAPI.fixture(named: Operations.GetMyNotificationSettings.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        data["time_zone"] = zone ?? NSNull()
        data["mode"] = mode
        root["data"] = data
        return [Operations.GetMyNotificationSettings.id: try JSONSerialization.data(withJSONObject: root)]
    }

    /// A prompt over `server`, which takes each save as the server does.
    private static func model(
        server: SettingsFixtureServer,
        heard: HeardRequests = HeardRequests(),
        status: @escaping @Sendable (String) -> Int? = { _ in nil }
    ) -> NotifyPromptModel {
        NotifyPromptModel(
            api: heard.fixtures(
                answering: { server.answer($0) },
                status: status,
                onRequest: { server.receive($0, body: $1) }
            ).client,
            authorizer: nil,
            state: NotifyPromptState()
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

    private static func zone(_ identifier: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> TimeZone {
        try #require(TimeZone(identifier: identifier), sourceLocation: sourceLocation)
    }

    // MARK: What it shows

    @Test(
        "Decisions only is preselected",
        arguments: [
            ("Asia/Kolkata", "22:00 to 7:00, India Standard Time"),
            ("Australia/Adelaide", "22:00 to 7:00, Australian Central Time"),
            ("America/St_Johns", "22:00 to 7:00, Newfoundland Time"),
        ]
    )
    func decisionsPreselected(zone identifier: String, detail: String) async throws {
        let heard = HeardRequests()
        let model = NotifyPromptModel(
            api: heard.fixtures(replacing: try Self.settings(zone: nil)).client,
            authorizer: nil,
            state: NotifyPromptState(),
            deviceZone: try Self.zone(identifier)
        )

        #expect(model.mode == .decisions)
        await model.load()

        #expect(model.mode == .decisions)
        #expect(model.quietHoursEnabled)
        // The clock times in the zone itself, not shifted by its half hour.
        #expect(model.quietHoursDetail(in: Locale(identifier: "en_GB")) == detail)
    }

    @Test("the server's zone is shown and not sent again")
    func storedZone() async throws {
        let heard = HeardRequests()
        let model = NotifyPromptModel(
            api: heard.fixtures().client,
            authorizer: nil,
            state: NotifyPromptState(),
            deviceZone: try Self.zone("Asia/Kolkata")
        )

        await model.load()
        #expect(model.quietHoursDetail(in: Locale(identifier: "en_GB")) == "22:00 to 7:00, United Kingdom Time")
        await model.turnOn()

        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["time_zone"] == nil)
    }

    @Test("a 12-hour locale reads the times its own way")
    func twelveHourTimes() async throws {
        let model = NotifyPromptModel(
            api: FixtureAPI().client,
            authorizer: nil,
            state: NotifyPromptState(),
            deviceZone: try Self.zone("Europe/London")
        )
        await model.load()

        let detail = model.quietHoursDetail(in: Locale(identifier: "en_US"))
        #expect(detail.contains("10:00"))
        #expect(detail.contains("PM"))
        #expect(detail.contains("22:00") == false)
    }

    /// The title and buttons are checked in German in `NotifyUITests`.
    @Test("the samples, choices and quiet hours read in German")
    func german() async throws {
        let german = Locale(identifier: "de")
        let model = NotifyPromptModel(
            api: FixtureAPI(replacing: try Self.settings(zone: nil)).client,
            authorizer: nil,
            state: NotifyPromptState(),
            deviceZone: try Self.zone("Asia/Kolkata")
        )
        await model.load()

        let samples = model.samples.map { $0.title.resolved(in: german) }
        #expect(samples == [
            "W2701 ist bereit zur Überprüfung",
            "Die Übernahme von W2702 ist abgelaufen",
            "Der After-Goal-Hook von G509 ist fehlgeschlagen",
        ])
        let first = try #require(model.samples.first?.body)
        #expect(first.resolved(in: german) == "Blockiert 3 Aufgaben")
        #expect(model.quietHoursDetail(in: german) == "22:00 bis 7:00, Indische Normalzeit")
        #expect(NotifyMode.allCases.map { $0.title.resolved(in: german) } == ["Nur wenn etwas blockiert", "Jedes Ereignis"])
        #expect(NotifyMode.allCases.map { $0.detail.resolved(in: german) } == [
            "Empfohlen. Überprüfungen, freigegebene Aufgaben, abgelaufene Übernahmen, fehlgeschlagene After-Goal-Hooks",
            "Auch abgeschlossene Überprüfungen und Ziele, Änderungen an Zielvorgaben, Erwähnungen und wartende Agenten",
        ])
        #expect(LocalizedStringResource.notifyQuietHours.resolved(in: german) == "Ruhezeiten")
    }

    @Test("each older sample sits 8 points further in, as a stack")
    func sampleInsets() {
        #expect(NotifySample.all.map(\.inset) == [0, 8, 16])
    }

    @Test("a stored Every event is checked, also when quiet hours were turned off before the answer")
    func storedMode() async throws {
        let stored = NotifyPromptModel(
            api: FixtureAPI(replacing: try Self.settings(zone: "Europe/London", mode: "every")).client,
            authorizer: nil,
            state: NotifyPromptState()
        )
        await stored.load()
        #expect(stored.mode == .every)

        let gate = RequestGate()
        let held = NotifyPromptModel(
            api: FixtureAPI(
                replacing: try Self.settings(zone: "Europe/London", mode: "every"),
                hold: { id in
                    if id == Operations.GetMyNotificationSettings.id { await gate.wait() }
                }
            ).client,
            authorizer: nil,
            state: NotifyPromptState()
        )
        async let loaded: Void = held.load()
        await gate.untilHeld()
        held.quietHoursEnabled = false
        gate.open()
        await loaded

        #expect(held.mode == .every)
        #expect(held.quietHoursEnabled == false)
    }

    /// Switches a person turned one by one, so the stored mode no longer says
    /// what they are, and the preset the prompt then checks.
    private nonisolated static let turnedOneByOne: [(stored: NotifyMode, on: [PushEvent], checked: NotifyMode)] = [
        (.every, PushEvent.decisions, .decisions),
        (.decisions, PushEvent.decisions + PushEvent.updates, .every),
        // They match neither preset, which Settings and the web call Custom.
        (.every, PushEvent.decisions + PushEvent.updates.dropLast(2), .every),
        (.decisions, PushEvent.decisions + [.agentSilent], .decisions),
        (.decisions, [], .decisions),
    ]

    @Test("the checked preset is the one the switches match, and the stored mode when they match neither", arguments: turnedOneByOne)
    func checkedModeFollowsTheSwitches(stored: NotifyMode, on: [PushEvent], checked: NotifyMode) async throws {
        var settings = try NamedOnlyPair.bothOff.settings(mode: stored)
        let isOn = { (event: PushEvent) in on.contains(event) }
        settings.switches = .init(
            reviewRequested: isOn(.reviewRequested),
            taskUnclaimed: isOn(.taskUnclaimed),
            claimExpired: isOn(.claimExpired),
            afterGoalFailed: isOn(.afterGoalFailed),
            taskReviewed: isOn(.taskReviewed),
            goalCompleted: isOn(.goalCompleted),
            targetStatusChanged: isOn(.targetStatusChanged),
            mentioned: isOn(.mentioned),
            agentWaiting: isOn(.agentWaiting),
            agentHookFailed: isOn(.agentHookFailed),
            agentSilent: isOn(.agentSilent)
        )
        let server = SettingsFixtureServer(settings)
        let model = Self.model(server: server)

        await model.load()
        #expect(model.mode == checked)
        await model.turnOn()

        // No preset was tapped, so none of the switches moved.
        #expect(server.current.switches == settings.switches)
    }

    @Test("a mode tapped before the answer is kept, and quiet hours still follow the server's")
    func modeTappedBeforeTheAnswer() async throws {
        let gate = RequestGate()
        var settings = try NamedOnlyPair.bothOn.settings(mode: .every)
        settings.quietHoursEnabled = false
        let server = SettingsFixtureServer(settings)
        let model = NotifyPromptModel(
            api: FixtureAPI(
                answering: { server.answer($0) },
                hold: { id in
                    if id == Operations.GetMyNotificationSettings.id { await gate.wait() }
                }
            ).client,
            authorizer: nil,
            state: NotifyPromptState()
        )
        async let loaded: Void = model.load()
        await gate.untilHeld()
        model.choose(.decisions)
        gate.open()
        await loaded

        #expect(model.mode == .decisions)
        #expect(model.quietHoursEnabled == false)
    }

    // MARK: Turn on

    @Test("Turn on asks permission then registers the token")
    func turnOn() async throws {
        let heard = HeardRequests()
        let api = heard.fixtures(replacing: try Self.settings(zone: nil)).client
        let push = PushRegistration(api: api, environment: .sandbox, memory: InMemoryPushTokenMemory())
        let authorizer = RecordingPushAuthorizing(isGranted: true, push: push)
        let state = NotifyPromptState()
        var closed = 0
        let model = NotifyPromptModel(
            api: api,
            authorizer: authorizer,
            state: state,
            deviceZone: try Self.zone("Asia/Kolkata"),
            done: { closed += 1 }
        )
        await model.load()

        await model.turnOn()
        let registration = try #require(authorizer.registrations.first)
        #expect(await registration.value)

        #expect(authorizer.steps == [.ask, .register])
        let device = try Self.sent(Self.deviceID, in: heard)
        #expect(device.count == 1)
        #expect(device.first?["push_token"] as? String == "c0ffee01")
        #expect(device.first?["push_environment"] as? String == "sandbox")
        let settings = try Self.sent(Self.settingsID, in: heard)
        #expect(settings.count == 1)
        // No preset was tapped, so the server's mode and switches stay.
        #expect(settings.first?["mode"] == nil)
        #expect(settings.first?["switches"] == nil)
        #expect(settings.first?["quiet_hours_enabled"] as? Bool == true)
        #expect(settings.first?["time_zone"] as? String == "Asia/Kolkata")
        #expect(state.isAnswered)
        #expect(closed == 1)
    }

    @Test("Every event and quiet hours off are what Turn on saves")
    func turnOnSavesChoices() async throws {
        let heard = HeardRequests()
        let model = NotifyPromptModel(
            api: heard.fixtures().client,
            authorizer: RecordingPushAuthorizing(isGranted: true),
            state: NotifyPromptState()
        )
        await model.load()
        model.choose(.every)
        model.quietHoursEnabled = false

        await model.turnOn()

        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["mode"] as? String == "every")
        #expect(body["quiet_hours_enabled"] as? Bool == false)
    }

    /// Each preset over every way the server can hold the hook failed and
    /// agent silent switches, with that mode stored and with the other.
    private nonisolated static let tapped = NotifyMode.allCases.flatMap { tapped in
        NotifyMode.allCases.flatMap { stored in
            NamedOnlyPair.allCases.map { (tapped: tapped, stored: stored, pair: $0) }
        }
    }

    @Test("a tapped mode sets its eleven switches on the server, the one already checked too", arguments: tapped)
    func tappedModeNamesTheTwo(tapped: NotifyMode, stored: NotifyMode, pair: NamedOnlyPair) async throws {
        let server = SettingsFixtureServer(try pair.settings(mode: stored))
        let heard = HeardRequests()
        let model = Self.model(server: server, heard: heard)
        await model.load()
        #expect(model.mode == stored)

        model.choose(tapped)
        #expect(model.mode == tapped)
        await model.turnOn()

        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["mode"] as? String == tapped.payload.rawValue)
        #expect((body["switches"] as? [String: Bool])?.count == 11)
        #expect(server.current.mode.value2 == tapped.payload.rawValue)
        // What Settings and the web page then show as this mode.
        #expect(SettingsValues(server.current).matchingMode == tapped)
    }

    @Test("with no mode tapped, switches set on the web stay as they are", arguments: NamedOnlyPair.allCases)
    func untappedKeepsTheSwitches(pair: NamedOnlyPair) async throws {
        var settings = try pair.settings(mode: .decisions)
        settings.switches.mentioned = true
        settings.switches.claimExpired = false
        let server = SettingsFixtureServer(settings)
        let heard = HeardRequests()
        let model = Self.model(server: server, heard: heard)
        await model.load()
        model.quietHoursEnabled.toggle()

        await model.turnOn()

        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["mode"] == nil)
        #expect(body["switches"] == nil)
        #expect(server.current.switches == settings.switches)
        #expect(server.current.quietHoursEnabled == (settings.quietHoursEnabled == false))
    }

    @Test("a mode changed on the web while the prompt shows is not written over")
    func modeChangedMeanwhile() async throws {
        let server = SettingsFixtureServer(try NamedOnlyPair.bothOff.settings(mode: .decisions))
        let model = Self.model(server: server)
        await model.load()
        // The web's settings page saves Every event with all eleven.
        let web = Components.Schemas.NotificationSettingsUpdate(mode: .every, switches: NotifyMode.every.preset.payload)
        server.receive(Self.settingsID, body: try JSONEncoder().encode(web))

        await model.turnOn()

        #expect(server.current.mode.value2 == "every")
        #expect(SettingsValues(server.current).matchingMode == .every)
    }

    @Test("a tapped mode goes again after a save that failed")
    func tappedModeAfterAFailedSave() async throws {
        let server = SettingsFixtureServer(try NamedOnlyPair.missing.settings(mode: .decisions))
        let heard = HeardRequests()
        let first = OSAllocatedUnfairLock(initialState: true)
        let model = Self.model(server: server, heard: heard, status: { id in
            guard id == Self.settingsID else { return nil }
            return first.withLock { isFirst in
                defer { isFirst = false }
                return isFirst ? 503 : nil
            }
        })
        await model.load()
        model.choose(.every)

        await model.turnOn()
        #expect(model.saveFailed)
        #expect(model.mode == .every)
        await model.turnOn()

        #expect(model.saveFailed == false)
        let bodies = try Self.sent(Self.settingsID, in: heard)
        #expect(bodies.count == 2)
        for body in bodies {
            #expect(body["mode"] as? String == "every")
            #expect((body["switches"] as? [String: Bool])?["agent_silent"] == true)
        }
    }

    @Test("denied permission saves settings without a token")
    func denied() async throws {
        let heard = HeardRequests()
        let api = heard.fixtures().client
        let push = PushRegistration(api: api, environment: .sandbox, memory: InMemoryPushTokenMemory())
        let authorizer = RecordingPushAuthorizing(isGranted: false, push: push)
        let state = NotifyPromptState()
        var closed = 0
        let model = NotifyPromptModel(api: api, authorizer: authorizer, state: state, done: { closed += 1 })
        await model.load()

        await model.turnOn()

        #expect(authorizer.steps == [.ask])
        #expect(heard.bodies(of: Self.deviceID).isEmpty)
        #expect(heard.bodies(of: Self.settingsID).count == 1)
        #expect(state.isAnswered)
        #expect(closed == 1)
    }

    @Test("a failed save keeps the prompt and says so, and Turn on tries again")
    func failedSave() async throws {
        let heard = HeardRequests()
        let first = OSAllocatedUnfairLock(initialState: true)
        let api = heard.fixtures(status: { id in
            guard id == Self.settingsID else { return nil }
            return first.withLock { isFirst in
                defer { isFirst = false }
                return isFirst ? 503 : nil
            }
        }).client
        let state = NotifyPromptState()
        var closed = 0
        let model = NotifyPromptModel(
            api: api,
            authorizer: RecordingPushAuthorizing(isGranted: true),
            state: state,
            done: { closed += 1 }
        )

        await model.turnOn()
        #expect(model.saveFailed)
        #expect(state.isAnswered == false)
        #expect(closed == 0)
        #expect(model.canAnswer)

        await model.turnOn()
        #expect(model.saveFailed == false)
        #expect(state.isAnswered)
        #expect(closed == 1)
        #expect(heard.bodies(of: Self.settingsID).count == 2)
    }

    @Test("a settings read that failed is made again before Turn on saves, so the server's zone stays")
    func readAgainBeforeSave() async throws {
        let heard = HeardRequests()
        let getID = Operations.GetMyNotificationSettings.id
        let first = OSAllocatedUnfairLock(initialState: true)
        let model = NotifyPromptModel(
            api: heard.fixtures(status: { id in
                guard id == getID else { return nil }
                return first.withLock { isFirst in
                    defer { isFirst = false }
                    return isFirst ? 503 : nil
                }
            }).client,
            authorizer: RecordingPushAuthorizing(isGranted: true),
            state: NotifyPromptState(),
            deviceZone: try Self.zone("Asia/Kolkata")
        )
        await model.load()

        await model.turnOn()

        #expect(heard.bodies(of: getID).count == 2)
        let body = try #require(try Self.sent(Self.settingsID, in: heard).first)
        #expect(body["time_zone"] == nil)
        #expect(model.saveFailed == false)
    }

    @Test("with no settings read at all, Turn on saves nothing and says so")
    func noReadNoSave() async throws {
        let heard = HeardRequests()
        let state = NotifyPromptState()
        let model = NotifyPromptModel(
            api: heard.fixtures(statuses: [Operations.GetMyNotificationSettings.id: 503]).client,
            authorizer: RecordingPushAuthorizing(isGranted: true),
            state: state,
            deviceZone: try Self.zone("Asia/Kolkata")
        )
        await model.load()

        await model.turnOn()

        #expect(model.saveFailed)
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
        #expect(state.isAnswered == false)
    }

    @Test("Turn on and Not now wait while a save is on its way")
    func oneSaveAtATime() async throws {
        let heard = HeardRequests()
        let gate = RequestGate()
        let state = NotifyPromptState()
        let model = NotifyPromptModel(
            api: heard.fixtures(hold: { id in
                if id == Self.settingsID { await gate.wait() }
            }).client,
            authorizer: RecordingPushAuthorizing(isGranted: true),
            state: state
        )

        async let saved: Void = model.turnOn()
        await gate.untilHeld()
        #expect(model.canAnswer == false)
        await model.turnOn()
        model.notNow()
        #expect(state.isAnswered == false)
        gate.open()
        await saved

        #expect(heard.bodies(of: Self.settingsID).count == 1)
        #expect(state.isAnswered)
    }

    // MARK: Showing once

    @Test("Not now never asks again on launch")
    func notNow() async throws {
        let heard = HeardRequests()
        let api = heard.fixtures().client
        let state = NotifyPromptState()
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let first = AppRouter(api: api, pushAuthorizer: authorizer, notifyPrompt: state)

        first.follow(.shell)
        #expect(first.sheet == .notify)
        first.notifyPromptModel().notNow()
        #expect(first.sheet == nil)
        #expect(state.isAnswered)
        #expect(authorizer.steps.isEmpty)

        let relaunched = AppRouter(api: api, pushAuthorizer: authorizer, notifyPrompt: state)
        relaunched.follow(.shell)
        #expect(relaunched.sheet == nil)
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
    }

    @Test("the answer is kept in the app's defaults across launches")
    func answerInDefaults() throws {
        let suite = "NotifyPromptModelTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(NotifyPromptState(defaults: defaults).isAnswered == false)
        NotifyPromptState(defaults: defaults).markAnswered()
        #expect(NotifyPromptState(defaults: defaults).isAnswered)
    }

    @Test("a later launch with notifications allowed asks for the token again")
    func laterLaunch() async throws {
        let authorizer = RecordingPushAuthorizing(isGranted: true)
        let router = AppRouter(
            api: FixtureAPI().client,
            pushAuthorizer: authorizer,
            notifyPrompt: NotifyPromptState(answered: true)
        )

        router.follow(.shell)
        await waitUntil { authorizer.steps == [.check, .register] }

        #expect(router.sheet == nil)
    }

    @Test("a later launch with notifications refused asks for no token")
    func laterLaunchRefused() async throws {
        let authorizer = RecordingPushAuthorizing(isGranted: false)
        let router = AppRouter(
            api: FixtureAPI().client,
            pushAuthorizer: authorizer,
            notifyPrompt: NotifyPromptState(answered: true)
        )

        router.follow(.shell)
        await waitUntil { authorizer.steps == [.check] }
        await Task.yield()

        #expect(authorizer.steps == [.check])
    }

    @Test("a sign-out forgets the token, so the next sign-in sends it again")
    func signOutForgetsToken() async throws {
        let memory = RecordingPushTokenMemory()
        let push = PushRegistration(api: FixtureAPI().client, environment: .sandbox, memory: memory)
        await push.register(token: RecordingPushAuthorizing.token)
        try #require(memory.digest() != nil)
        let router = AppRouter(api: FixtureAPI().client, push: push)

        router.follow(.signIn)
        await waitUntil { memory.cleared == 1 }

        #expect(memory.digest() == nil)
    }

    @Test("Sign out has iOS drop the token, and the next sign-in asks for one again")
    func signOutThenSignIn() async throws {
        let heard = HeardRequests()
        let api = heard.fixtures().client
        let push = PushRegistration(api: api, environment: .sandbox, memory: RecordingPushTokenMemory())
        let authorizer = RecordingPushAuthorizing(isGranted: true, push: push)
        let router = AppRouter(
            api: api,
            push: push,
            pushAuthorizer: authorizer,
            notifyPrompt: NotifyPromptState(answered: true),
            signInStore: MemorySignInStore(signedIn: true)
        )
        router.follow(.shell)
        await waitUntil { authorizer.registrations.count == 1 }
        let first = try #require(authorizer.registrations.first)
        #expect(await first.value)

        await router.settingsModel().signOut()
        #expect(authorizer.steps == [.check, .register, .unregister])
        router.follow(.signIn)
        router.follow(.shell)
        await waitUntil { authorizer.registrations.count == 2 }
        let second = try #require(authorizer.registrations.last)

        // The forgotten token goes to the server again for the new device.
        #expect(await second.value)
        #expect(authorizer.steps == [.check, .register, .unregister, .check, .register])
        let tokens = heard.bodies(of: Self.deviceID).map { body in
            body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["push_token"] as? String
        }
        // The made-up token, never a real one.
        #expect(tokens == ["c0ffee01", "", "c0ffee01"])
    }

    @Test("an answer from before a sign-out leaves the next prompt open")
    func answerAfterSignOut() async throws {
        let gate = RequestGate()
        let state = NotifyPromptState()
        let router = AppRouter(
            api: FixtureAPI(hold: { id in
                if id == Self.settingsID { await gate.wait() }
            }).client,
            pushAuthorizer: RecordingPushAuthorizing(isGranted: false),
            notifyPrompt: state
        )
        router.follow(.shell)
        let model = router.notifyPromptModel()

        async let saved: Void = model.turnOn()
        await gate.untilHeld()
        router.follow(.signIn)
        router.follow(.shell)
        #expect(router.sheet == .notify)
        gate.open()
        await saved

        #expect(router.sheet == .notify)
        #expect(state.isAnswered == false)
    }

    @Test("a sign-out while Turn on reads the settings saves nothing for the next person")
    func signOutWhileReading() async throws {
        let gate = RequestGate()
        let heard = HeardRequests()
        let api = heard.fixtures(hold: { id in
            if id == Operations.GetMyNotificationSettings.id { await gate.wait() }
        }).client
        let state = NotifyPromptState()
        let authorizer = RecordingPushAuthorizing(isGranted: false)
        let router = AppRouter(api: api, pushAuthorizer: authorizer, notifyPrompt: state)
        router.follow(.shell)
        // No read has answered yet, so Turn on makes one before it saves.
        let model = router.notifyPromptModel()
        defer { gate.open() }

        let turningOn = Task { await model.turnOn() }
        await gate.untilHeld()
        router.follow(.signIn)
        router.follow(.shell)
        gate.open()
        await turningOn.value

        #expect(authorizer.steps == [.ask])
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
        #expect(state.isAnswered == false)
        #expect(model.saveFailed == false)
        #expect(router.sheet == .notify)
    }

    @Test("an answer from iOS after a sign-out asks for no token and saves nothing", arguments: [PushPermission.allowed, .refused])
    func iOSAnswersAfterSignOut(answer: PushPermission) async throws {
        let gate = RequestGate()
        let heard = HeardRequests()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: answer)
        authorizer.askGate = gate
        let state = NotifyPromptState()
        let router = AppRouter(api: heard.fixtures().client, pushAuthorizer: authorizer, notifyPrompt: state)
        router.follow(.shell)
        let model = router.notifyPromptModel()
        defer { gate.open() }

        // The server ended the sign-in under iOS's prompt, and the next
        // person signed in: neither the token nor the choices are theirs.
        let turningOn = Task { await model.turnOn() }
        await gate.untilHeld()
        router.follow(.signIn)
        router.follow(.shell)
        gate.open()
        await turningOn.value

        #expect(authorizer.steps == [.ask])
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
        // The next person's prompt still waits for an answer of its own.
        #expect(state.isAnswered == false)
        #expect(router.sheet == .notify)
    }

    @Test("after Not now, coming back to the front opens no prompt, asks nothing and saves nothing")
    func notNowThenBack() async throws {
        let heard = HeardRequests()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let router = AppRouter(
            api: heard.fixtures().client,
            pushAuthorizer: authorizer,
            notifyPrompt: NotifyPromptState()
        )
        router.follow(.shell)
        router.notifyPromptModel().notNow()
        #expect(router.sheet == nil)

        await router.cameToFront()

        #expect(authorizer.steps == [.check])
        #expect(router.sheet == nil)
        #expect(heard.bodies(of: Self.settingsID).isEmpty)
        // Settings offers it instead.
        let settings = router.settingsModel()
        await settings.notificationAccess.read()
        #expect(settings.notificationAccess.row == .turnOn)
    }
}
