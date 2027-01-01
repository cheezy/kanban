import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The values the Settings sheet is built from: the clock times, the
/// switches and presets, the request each change sends, the device's
/// signed-in line and the time zone search.
struct SettingsValueTests {
    private static let london = TimeZone(identifier: "Europe/London") ?? .gmt

    private static func values(zone: String? = "Europe/London") -> SettingsValues {
        SettingsValues(
            mode: .decisions,
            switches: NotifyMode.decisions.preset,
            quietHoursEnabled: false,
            quietStart: ClockTime(hour: 22, minute: 0),
            quietEnd: ClockTime(hour: 7, minute: 0),
            timeZone: zone
        )
    }

    // MARK: Clock times

    @Test("a server time reads with or without its seconds", arguments: ["07:05", "07:05:00"])
    func serverTime(text: String) throws {
        let time = try #require(ClockTime(server: text))

        #expect(time == ClockTime(hour: 7, minute: 5))
        #expect(time.server == "07:05")
    }

    @Test("a time the server never sends reads as nothing", arguments: ["24:00", "7", "ab:cd", "07:60", ""])
    func badServerTime(text: String) {
        #expect(ClockTime(server: text) == nil)
    }

    @Test("a time keeps its clock reading in its own zone")
    func timeInZone() throws {
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let time = ClockTime(hour: 22, minute: 30)

        #expect(ClockTime(date: time.date(in: kolkata), in: kolkata) == time)
        #expect(time.text(in: Locale(identifier: "en_US"), zone: kolkata) == "10:30\u{202F}PM")
        #expect(time.text(in: Locale(identifier: "de"), zone: Self.london) == "22:30")
    }

    // MARK: Switches and presets

    @Test("each preset is matched by its own switches only")
    func presetsMatch() {
        #expect(NotifyMode(matching: NotifyMode.decisions.preset) == .decisions)
        #expect(NotifyMode(matching: NotifyMode.every.preset) == .every)
        var custom = NotifyMode.decisions.preset
        custom[.mentioned] = true
        #expect(NotifyMode(matching: custom) == nil)
    }

    /// The mode each stored answer shows as, which is what the web page's
    /// `mode_value/1` makes of the same eleven switches: a preset only when
    /// every switch is as it sets them, the two it leaves alone too.
    private nonisolated static let shownModes: [(stored: NotifyMode, pair: NamedOnlyPair, shown: NotifyMode?)] = [
        (.every, .bothOn, .every),
        (.every, .hookOnly, nil),
        (.every, .silentOnly, nil),
        (.every, .bothOff, nil),
        (.every, .missing, nil),
        (.decisions, .bothOn, nil),
        (.decisions, .hookOnly, nil),
        (.decisions, .silentOnly, nil),
        (.decisions, .bothOff, .decisions),
        (.decisions, .missing, .decisions),
    ]

    @Test("that answer shows Custom or Every event as the web page does", arguments: shownModes)
    func storedModeReads(stored: NotifyMode, pair: NamedOnlyPair, shown: NotifyMode?) throws {
        let values = SettingsValues(try pair.settings(mode: stored))

        #expect(values.mode == stored)
        #expect(values.matchingMode == shown)
    }

    @Test("the switches' payload names all eleven")
    func switchesPayload() {
        let payload = NotifyMode.decisions.preset.payload.additionalProperties

        #expect(payload.count == 11)
        #expect(payload["agent_hook_failed"] == false)
        #expect(payload["agent_silent"] == false)
        let on = Set(payload.filter { $0.value }.keys)
        #expect(on == Set(PushEvent.decisions.map { $0.rawValue }))
    }

    @Test("a switch this app does not know leaves the others as they are")
    func unknownSwitch() throws {
        let answer = Data(#"""
            {"review_requested": true, "task_unclaimed": false, "claim_expired": false,
             "after_goal_failed": false, "task_reviewed": false, "goal_completed": false,
             "target_status_changed": false, "mentioned": false, "agent_waiting": true,
             "a_later_event": true}
            """#.utf8)

        let switches = try JSONDecoder().decode(Components.Schemas.PushSwitches.self, from: answer)

        #expect(PushSwitchSet(switches) == PushSwitchSet(on: [.reviewRequested, .agentWaiting]))
    }

    /// What an answer's two newest switches decode from and read as: left
    /// out, null, and each on alone.
    private nonisolated static let newestSwitches: [(json: String, on: Set<PushEvent>)] = [
        ("", []),
        (#", "agent_hook_failed": null, "agent_silent": null"#, []),
        (#", "agent_hook_failed": false, "agent_silent": false"#, []),
        (#", "agent_hook_failed": true"#, [.agentHookFailed]),
        (#", "agent_silent": true"#, [.agentSilent]),
        (#", "agent_hook_failed": true, "agent_silent": true"#, [.agentHookFailed, .agentSilent]),
    ]

    @Test("missing keys read as off", arguments: newestSwitches)
    func missingKeysReadOff(json: String, on: Set<PushEvent>) throws {
        let answer = Data(#"""
            {"review_requested": true, "task_unclaimed": false, "claim_expired": false,
             "after_goal_failed": false, "task_reviewed": false, "goal_completed": false,
             "target_status_changed": false, "mentioned": false, "agent_waiting": false\#(json)}
            """#.utf8)

        let switches = PushSwitchSet(try JSONDecoder().decode(Components.Schemas.PushSwitches.self, from: answer))

        #expect(switches == PushSwitchSet(on: on.union([.reviewRequested])))
    }

    @Test("there are eleven switches, seven of them updates")
    func eventGroups() {
        #expect(PushEvent.allCases.count == 11)
        #expect(PushEvent.decisions.count == 4)
        #expect(PushEvent.updates.count == 7)
        // Last under Updates, as on the board.
        #expect(PushEvent.updates.suffix(3) == [.agentWaiting, .agentHookFailed, .agentSilent])
        #expect(PushEvent.agentHookFailed.rawValue == "agent_hook_failed")
        #expect(PushEvent.agentSilent.rawValue == "agent_silent")
        #expect(PushEvent.agentHookFailed.dot == .stBlocked)
        #expect(PushEvent.agentSilent.dot == .ink2)
        #expect(Set(PushEvent.decisions + PushEvent.updates) == Set(PushEvent.allCases))
        #expect(PushEvent.decisions.allSatisfy { $0.isDecision })
        #expect(PushEvent.updates.allSatisfy { $0.isDecision == false })
    }

    // MARK: What a change sends

    @Test("a mode goes with every switch of its preset")
    func modeUpdate() {
        let update = SettingsChange.mode(.every).update(from: Self.values(), deviceZone: Self.london)

        #expect(update.mode == .every)
        #expect(update.switches?.additionalProperties.count == 11)
        #expect(update.switches?.additionalProperties.values.allSatisfy { $0 } == true)
    }

    @Test("one switch goes alone, so a save names no switch the person left", arguments: PushEvent.allCases)
    func oneSwitchUpdate(event: PushEvent) {
        let update = SettingsChange.event(event, isOn: true).update(from: Self.values(), deviceZone: Self.london)

        #expect(update.mode == nil)
        #expect(update.switches?.additionalProperties == [event.rawValue: true])
    }

    @Test("quiet hours turned on send the phone's zone only while the server has none")
    func quietHoursUpdate() throws {
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))

        let none = SettingsChange.quietHours(isOn: true).update(from: Self.values(zone: nil), deviceZone: kolkata)
        let stored = SettingsChange.quietHours(isOn: true).update(from: Self.values(), deviceZone: kolkata)
        let off = SettingsChange.quietHours(isOn: false).update(from: Self.values(zone: nil), deviceZone: kolkata)

        #expect(none.timeZone == "Asia/Kolkata")
        #expect(stored.timeZone == nil)
        #expect(off.timeZone == nil)
    }

    @Test("choosing a mode shows its preset at once")
    func modeApplied() {
        let changed = SettingsChange.mode(.every).applied(to: Self.values())

        #expect(changed.mode == .every)
        #expect(changed.switches == NotifyMode.every.preset)
    }

    // MARK: This device

    @Test(
        "the device line says when an admin can sign it out",
        arguments: [("org_admin", "Signed in 2 Nov 2026"), ("member", "Signed in 2 Nov 2026 · your admin can sign it out")]
    )
    func signedInLine(role: String, line: String) async throws {
        let fixture = try FixtureAPI.fixture(named: Operations.GetMe.id)
        var root = try #require(try JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var data = try #require(root["data"] as? [String: Any])
        var organization = try #require(data["organization"] as? [String: Any])
        organization["role"] = role
        data["organization"] = organization
        root["data"] = data
        let api = FixtureAPI(replacing: [Operations.GetMe.id: try JSONSerialization.data(withJSONObject: root)])
        let me = try await api.client.getMe().ok.body.json.data

        let account = SettingsAccount(me)

        #expect(account.signedInLine(in: Locale(identifier: "en_GB"), zone: Self.london) == line)
        #expect(account.deviceName == "Alex's iPhone")
        #expect(account.organization == "Example Co")
    }

    // MARK: Time zone search

    @Test("the zone search matches a city, a name or a tz name, ignoring case and accents", arguments: [
        ("london", "Europe/London"),
        ("SAO PAULO", "America/Sao_Paulo"),
        ("são", "America/Sao_Paulo"),
        ("India Standard", "Asia/Kolkata"),
        ("asia/tok", "Asia/Tokyo"),
    ])
    func zoneSearch(query: String, identifier: String) {
        let search = TimeZoneSearch(identifiers: ["Europe/London", "America/Sao_Paulo", "Asia/Kolkata", "Asia/Tokyo"])

        let choices = search.choices(matching: query, in: Locale(identifier: "en_GB"))

        #expect(choices.map(\.id) == [identifier])
    }

    @Test("a blank search lists every zone by city, and a miss lists none")
    func zoneSearchAllAndNone() {
        let search = TimeZoneSearch(identifiers: ["Europe/London", "America/Sao_Paulo", "Asia/Kolkata"])
        let locale = Locale(identifier: "en_GB")

        #expect(search.choices(matching: "  ", in: locale).map(\.city) == ["Kolkata", "London", "Sao Paulo"])
        #expect(search.choices(matching: "Atlantis", in: locale).isEmpty)
    }
}
