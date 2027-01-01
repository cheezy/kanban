import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// When the device's time zone goes to the server, and what the app
/// remembers of it: only when it differs from the last one sent, never with
/// every request or on every start.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DeviceZoneTests {
    private nonisolated static let paris = "Europe/Paris"
    private nonisolated static let tokyo = "Asia/Tokyo"
    private nonisolated static let lima = "America/Lima"

    /// A router whose shell shows, with the zone sender of `server`.
    private static func signedIn(
        _ server: DeviceZoneServer,
        memory: any DeviceZoneMemory,
        connectivity: Connectivity = .offline,
        store: (any SignInStoring)? = nil
    ) -> AppRouter {
        let router = AppRouter(
            api: server.api,
            connectivity: connectivity,
            zone: server.deviceZone(memory: memory),
            signInStore: store
        )
        router.follow(.shell)
        return router
    }

    /// What signing in needs, whose exchange sends `zone`.
    private static func services(
        _ server: DeviceZoneServer,
        sends zone: String?,
        telling deviceZone: DeviceZone,
        store: any SignInStoring = MemorySignInStore()
    ) -> SignInServices {
        SignInServices(
            store: store,
            api: server.api,
            keyMaker: StubApprovalKeyMaker(),
            device: DeviceDetails(name: "Pat's iPhone", deviceClass: .phone, timeZone: zone),
            zone: deviceZone
        )
    }

    // MARK: Sent when it changed

    @Test("a changed zone is sent once")
    func changedZoneOnce() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)

        await zone.tell()
        await zone.tell()

        // The zone alone: nothing else of the device goes with it.
        #expect(server.bodies == [["time_zone": Self.tokyo]])
        #expect(memory.zone() == Self.tokyo)
    }

    @Test("the next start in the same zone sends nothing")
    func nextStart() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)

        await server.deviceZone(memory: memory).tell()
        await server.deviceZone(memory: memory).tell()

        #expect(server.zones == [Self.tokyo])
    }

    /// As on the first start of this version, over a sign-in of an older one.
    @Test("a zone nothing is remembered of is sent once")
    func nothingRemembered() async {
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory()

        await server.deviceZone(memory: memory).tell()
        await server.deviceZone(memory: memory).tell()

        #expect(server.zones == [Self.paris])
    }

    @Test("the app's own memory lasts past the object that wrote it")
    func memoryLasts() {
        let key = "test.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        #expect(DefaultsDeviceZoneMemory(key: key).zone() == nil)

        DefaultsDeviceZoneMemory(key: key).record(Self.lima)
        #expect(DefaultsDeviceZoneMemory(key: key).zone() == Self.lima)

        DefaultsDeviceZoneMemory(key: key).record(nil)
        #expect(DefaultsDeviceZoneMemory(key: key).zone() == nil)
    }

    @Test("without a client nothing is remembered as sent")
    func noClient() async {
        let memory = InMemoryDeviceZoneMemory()

        await DeviceZone(api: nil, memory: memory, current: { Self.paris }).tell()

        #expect(memory.zone() == nil)
    }

    // MARK: A send that fails, and offline

    @Test("a failed send is tried again and not marked as sent", arguments: [Int?.none, 401, 422, 503])
    func failedSend(status: Int?) async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)
        if let status { server.answer(status: status) } else { server.setOffline(true) }

        await zone.tell()
        #expect(memory.zone() == nil, "a zone the server never took was marked as sent, or the old one kept")
        #expect(server.zones == [Self.tokyo])

        server.answer(status: nil)
        server.setOffline(false)
        await zone.tell()
        await zone.tell()

        #expect(server.zones == [Self.tokyo, Self.tokyo])
        #expect(memory.zone() == Self.tokyo)
    }

    @Test("an unsent zone is sent at the next connection")
    func unsentAtNextConnection() async {
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let connection = ConnectivitySwitch(online: false)
        let router = Self.signedIn(server, memory: memory, connectivity: connection.connectivity)
        let following = Task { await router.followDeviceZone() }
        defer { following.cancel() }
        await waitUntil { connection.isListening }

        // Two zones while offline: only the one it is in now matters.
        server.move(to: Self.lima)
        server.move(to: Self.tokyo)
        await settle()
        #expect(server.bodies.isEmpty, "a zone set out with no connection")

        connection.set(online: true)
        await waitUntil { memory.zone() == Self.tokyo }
        #expect(server.zones == [Self.tokyo])

        // Connections with nothing new to say send nothing.
        connection.set(online: false)
        await settle()
        connection.set(online: true)
        await settle()
        #expect(server.zones == [Self.tokyo])
    }

    @Test("a zone that failed to go out goes at the next connection")
    func failedThenConnected() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let connection = ConnectivitySwitch(online: true)
        let router = Self.signedIn(server, memory: memory, connectivity: connection.connectivity)
        server.setOffline(true)
        let following = Task { await router.followDeviceZone() }
        defer { following.cancel() }
        await waitUntil { server.zones == [Self.tokyo] }

        connection.set(online: false)
        await settle()
        server.setOffline(false)
        connection.set(online: true)
        await waitUntil { memory.zone() == Self.tokyo }

        #expect(server.zones == [Self.tokyo, Self.tokyo])
    }

    @Test("a zone changed and changed back while offline is not sent")
    func changedBack() async {
        let server = DeviceZoneServer(zone: Self.paris)
        let connection = ConnectivitySwitch(online: false)
        let router = Self.signedIn(
            server,
            memory: InMemoryDeviceZoneMemory(Self.paris),
            connectivity: connection.connectivity
        )
        let following = Task { await router.followDeviceZone() }
        defer { following.cancel() }
        await waitUntil { connection.isListening }

        server.move(to: Self.tokyo)
        server.move(to: Self.paris)
        connection.set(online: true)
        await settle()

        #expect(server.bodies.isEmpty)
    }

    // MARK: While a send is on its way

    @Test("two looks at once send the zone once")
    func twoAtOnce() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let zone = server.deviceZone(memory: InMemoryDeviceZoneMemory(Self.paris))
        let gate = server.holdNextUpdate()
        defer { gate.open() }

        let first = Task { await zone.tell() }
        await gate.untilHeld()
        let second = Task { await zone.tell() }
        await settle()
        #expect(server.bodies.count == 1, "the same zone set out twice")
        gate.open()
        #expect(await first.value)
        #expect(await second.value, "the look that waited never heard the zone was taken")

        #expect(server.zones == [Self.tokyo])
    }

    @Test("a zone that changes during a send goes after it")
    func changedDuringASend() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)
        let gate = server.holdNextUpdate()
        defer { gate.open() }

        let first = Task { await zone.tell() }
        await gate.untilHeld()
        server.move(to: Self.lima)
        let second = Task { await zone.tell() }
        await settle()
        #expect(server.zones == [Self.tokyo], "the newer zone could land before the older one")
        gate.open()
        #expect(await first.value)
        #expect(await second.value)

        #expect(server.zones == [Self.tokyo, Self.lima])
        #expect(memory.zone() == Self.lima)
    }

    @Test("a look given up on leaves the zone to the next one")
    func cancelledLook() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)
        let gate = server.holdNextUpdate()
        defer { gate.open() }

        // The app goes to the back while the zone is on its way.
        let first = Task { await zone.tell() }
        await gate.untilHeld()
        // The system fails a request given up on; the fixtures would answer.
        server.setOffline(true)
        first.cancel()
        #expect(await first.value == false)
        #expect(memory.zone() == nil)

        server.setOffline(false)
        await zone.tell()

        #expect(server.zones == [Self.tokyo, Self.tokyo])
        #expect(memory.zone() == Self.tokyo)
    }

    /// The server may have taken a zone whose answer never came back, so the
    /// zone the device is in now goes again, the one last remembered too.
    @Test("a send whose answer was lost is settled though the device moved back")
    func lostAnswerThenBack() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)
        let gate = server.holdNextUpdate()
        defer { gate.open() }
        let first = Task { await zone.tell() }
        await gate.untilHeld()
        server.setOffline(true)
        gate.open()
        #expect(await first.value == false)

        server.move(to: Self.paris)
        server.setOffline(false)
        await zone.tell()
        await zone.tell()

        #expect(server.zones == [Self.tokyo, Self.paris])
        #expect(memory.zone() == Self.paris)
    }

    @Test("an app stopped during a send settles the zone at the next start")
    func stoppedDuringASend() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let gate = server.holdNextUpdate()
        defer { gate.open() }
        let stopped = server.deviceZone(memory: memory)
        let first = Task { await stopped.tell() }
        await gate.untilHeld()

        server.move(to: Self.paris)
        await server.deviceZone(memory: memory).tell()
        #expect(server.zones == [Self.tokyo, Self.paris])

        gate.open()
        _ = await first.value
    }

    // MARK: Returning to the app

    @Test("returning to the app after a zone change sends it")
    func returningSendsAChange() async {
        let server = DeviceZoneServer(zone: Self.paris)
        let router = Self.signedIn(server, memory: InMemoryDeviceZoneMemory(Self.paris))
        await router.cameToFront()
        #expect(server.bodies.isEmpty, "a start in the same zone sent it again")

        server.move(to: Self.tokyo)
        await router.cameToFront()
        await router.cameToFront()

        #expect(server.zones == [Self.tokyo])
    }

    @Test("returning at Sign in sends nothing", arguments: [RootScreen.signIn, .waiting])
    func returningSignedOut(screen: RootScreen) async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let router = Self.signedIn(server, memory: InMemoryDeviceZoneMemory(Self.paris))
        router.follow(screen)

        await router.cameToFront()

        #expect(server.bodies.isEmpty)
    }

    @Test("returning while signing out sends nothing, and neither does the connection's return")
    func returningWhileSigningOut() async {
        let clearing = RequestGate()
        let server = DeviceZoneServer(zone: Self.paris)
        let connection = ConnectivitySwitch(online: true)
        let router = Self.signedIn(
            server,
            memory: InMemoryDeviceZoneMemory(Self.paris),
            connectivity: connection.connectivity,
            store: InterruptedSignInStore(whileClearing: { await clearing.wait() })
        )
        let following = Task { await router.followDeviceZone() }
        defer {
            following.cancel()
            clearing.open()
        }
        await waitUntil { connection.isListening }
        await settle()

        let signingOut = Task { await router.settingsModel().signOut() }
        await clearing.untilHeld()
        server.move(to: Self.tokyo)
        await router.cameToFront()
        #expect(server.bodies.isEmpty, "the app's return sent it")

        connection.set(online: false)
        await settle()
        connection.set(online: true)
        await settle()
        #expect(server.bodies.isEmpty, "the connection's return sent it")
        clearing.open()
        await signingOut.value
    }

    @Test("a slow answer to the zone holds up nothing the shell shows")
    func slowAnswer() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let router = Self.signedIn(server, memory: InMemoryDeviceZoneMemory(Self.paris))
        let gate = server.holdNextUpdate()
        defer { gate.open() }

        let returning = Task { await router.cameToFront() }
        await gate.untilHeld()
        await waitUntil { router.person != nil }

        gate.open()
        await returning.value
    }

    // MARK: The targets, worked out in the zone

    /// The refresh asks for the targets beside the send, so its list can
    /// still be in the old zone.
    @Test("the targets are read again once the server took the new zone")
    func targetsInTheNewZone() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let router = Self.signedIn(server, memory: InMemoryDeviceZoneMemory(Self.paris))
        let gate = server.holdNextUpdate()
        defer { gate.open() }

        let returning = Task { await router.cameToFront() }
        await gate.untilHeld()
        await waitUntil { router.person != nil }
        #expect(server.targetReads == 1)
        gate.open()
        await returning.value
        #expect(server.targetReads == 2)

        await router.cameToFront()
        #expect(server.targetReads == 3, "a return in the same zone read the targets twice")
    }

    @Test("a zone the server did not take reads no targets again", arguments: [Int?.none, 422, 503])
    func targetsAfterAFailedSend(status: Int?) async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let router = Self.signedIn(server, memory: InMemoryDeviceZoneMemory(Self.paris))
        if let status { server.answer(status: status) } else { server.setOffline(true) }

        await router.cameToFront()

        #expect(server.zones == [Self.tokyo])
        #expect(server.targetReads == 1)
    }

    @Test("a zone taken while signing out reads no targets again")
    func targetsWhileSigningOut() async {
        let clearing = RequestGate()
        let server = DeviceZoneServer(zone: Self.tokyo)
        let router = Self.signedIn(
            server,
            memory: InMemoryDeviceZoneMemory(Self.paris),
            store: InterruptedSignInStore(whileClearing: { await clearing.wait() })
        )
        let gate = server.holdNextUpdate()
        defer {
            gate.open()
            clearing.open()
        }
        let returning = Task { await router.cameToFront() }
        await gate.untilHeld()
        await waitUntil { router.person != nil }

        let signingOut = Task { await router.settingsModel().signOut() }
        await clearing.untilHeld()
        gate.open()
        await returning.value

        #expect(server.targetReads == 1)
        clearing.open()
        await signingOut.value
    }

    // MARK: Signing in and out

    @Test("a sign-in that sent the zone leaves nothing to send")
    func signInSent() async throws {
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory(Self.lima)
        let zone = server.deviceZone(memory: memory)
        let services = Self.services(server, sends: Self.paris, telling: zone)

        try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .allow))
        await zone.tell()

        #expect(memory.zone() == Self.paris)
        #expect(server.bodies.isEmpty)
    }

    /// The details a sign-in sends are read at launch, and a device can move
    /// before the person signs in.
    @Test("a sign-in that sent an older zone, or none, leaves the device's to send", arguments: [lima, nil])
    func signInSentAnother(sent: String?) async throws {
        let server = DeviceZoneServer(zone: Self.paris)
        let zone = server.deviceZone(memory: InMemoryDeviceZoneMemory(Self.paris))
        let services = Self.services(server, sends: sent, telling: zone)

        try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .allow))
        await zone.tell()

        #expect(server.zones == [Self.paris])
    }

    /// The app can be stopped before the tokens are kept, and then the device
    /// still has its last sign-in's, and the zone the server holds for it.
    @Test("the zone counts as sent only once the sign-in is kept")
    func keptBeforeSent() async throws {
        let saving = RequestGate()
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory(Self.lima)
        let store = InterruptedSignInStore(whileSaving: { await saving.wait() })
        let services = Self.services(server, sends: Self.paris, telling: server.deviceZone(memory: memory), store: store)
        defer { saving.open() }

        let signingIn = Task { try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .allow)) }
        await saving.untilHeld()
        #expect(memory.zone() == Self.lima)

        saving.open()
        try await signingIn.value
        #expect(memory.zone() == Self.paris)
    }

    /// A new approval key signs in again while the shell still shows, which
    /// can look at the zone with the last sign-in's tokens meanwhile.
    @Test("a zone sent while the sign-in was being kept goes again with the new sign-in")
    func sentWhileSaving() async throws {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)
        let store = InterruptedSignInStore(whileSaving: { await zone.tell() })
        let services = Self.services(server, sends: Self.paris, telling: zone, store: store)

        try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .allow))
        await waitUntil { server.zones == [Self.tokyo, Self.tokyo] }
        await waitUntil { memory.zone() == Self.tokyo }
    }

    @Test("a cancelled sign-in keeps what was last sent")
    func signInCancelled() async {
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory(Self.lima)
        let services = Self.services(server, sends: Self.paris, telling: server.deviceZone(memory: memory))

        await #expect(throws: SignInError.cancelled) {
            try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .cancel))
        }

        #expect(memory.zone() == Self.lima)
    }

    @Test("a sign-in the Keychain refused keeps the zone the last one sent")
    func signInNotKept() async {
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory(Self.lima)
        let services = Self.services(
            server,
            sends: Self.paris,
            telling: server.deviceZone(memory: memory),
            store: MemorySignInStore(refusal: .keychain(-25308))
        )

        await #expect(throws: SignInError.failed) {
            try await OAuthSignIn.run(services, web: StubWebAuthenticator(outcome: .allow))
        }

        #expect(memory.zone() == Self.lima)
    }

    @Test("a sign-out forgets the zone, whatever screen follows", arguments: [RootScreen.signIn, .waiting])
    func signOutForgets(screen: RootScreen) async {
        let server = DeviceZoneServer(zone: Self.paris)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let router = Self.signedIn(server, memory: memory)

        router.follow(screen)
        await waitUntil { memory.zone() == nil }
        #expect(server.bodies.isEmpty, "the sign-out itself sent the zone")

        router.follow(.shell)
        await router.cameToFront()
        #expect(server.zones == [Self.paris])
    }

    @Test("a send on its way through a sign-out is not remembered, and holds up no later one")
    func signOutDuringASend() async {
        let server = DeviceZoneServer(zone: Self.tokyo)
        let memory = InMemoryDeviceZoneMemory(Self.paris)
        let zone = server.deviceZone(memory: memory)
        let (old, new) = (server.holdNextUpdate(), server.holdNextUpdate())
        defer {
            old.open()
            new.open()
        }

        let first = Task { await zone.tell() }
        await old.untilHeld()
        let waiting = Task { await zone.tell() }
        await settle()
        await zone.forget()
        #expect(await first.value == false)
        #expect(await waiting.value == false)
        #expect(memory.zone() == nil, "the last sign-in's answer was remembered")
        #expect(server.bodies.count == 1, "a look from before the sign-out sent the zone after it")

        let next = Task { await zone.tell() }
        await new.untilHeld()
        new.open()
        #expect(await next.value)
        #expect(memory.zone() == Self.tokyo)
        #expect(server.zones == [Self.tokyo, Self.tokyo])
    }
}
