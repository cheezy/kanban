import Foundation
import os
import Testing

@testable import StrideKit

/// The device-update bodies a fixture client sent, in order.
private final class SentDevices: Sendable {
    private let bodies = OSAllocatedUnfairLock<[[String: String]]>(initialState: [])

    var all: [[String: String]] { bodies.withLock { $0 } }

    func record(_ id: String, _ body: Data?) {
        guard id == Operations.UpdateCurrentDevice.id, let body,
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: String]
        else { return }

        bodies.withLock { $0.append(json) }
    }
}

@Suite(.timeLimit(.minutes(1)))
struct PushRegistrationTests {
    private static let tokenA = Data([0xAB, 0x01, 0xFF, 0x10])
    private static let tokenB = Data([0x00, 0x7F, 0xC3])

    @Test("a changed token re-registers")
    func changedToken() async throws {
        let sent = SentDevices()
        let push = PushRegistration(
            api: FixtureAPI(onSend: sent.record).client,
            environment: .sandbox,
            memory: InMemoryPushTokenMemory()
        )

        #expect(await push.register(token: Self.tokenA))
        #expect(await push.register(token: Self.tokenA))
        #expect(sent.all.count == 1)

        #expect(await push.register(token: Self.tokenB))
        #expect(sent.all.map { $0["push_token"] } == ["ab01ff10", "007fc3"])
    }

    @Test(
        "the token goes as lower-case hex with its build's environment",
        arguments: [
            (PushRegistration.Environment.sandbox, "sandbox"),
            (PushRegistration.Environment.production, "production"),
        ]
    )
    func body(environment: PushRegistration.Environment, sent expected: String) async throws {
        let sent = SentDevices()
        let push = PushRegistration(
            api: FixtureAPI(onSend: sent.record).client,
            environment: environment,
            memory: InMemoryPushTokenMemory()
        )

        await push.register(token: Self.tokenA)

        #expect(sent.all == [["push_token": "ab01ff10", "push_environment": expected]])
    }

    @Test("a token from the other environment registers again")
    func otherEnvironment() async throws {
        let sent = SentDevices()
        let api = FixtureAPI(onSend: sent.record).client
        let memory = InMemoryPushTokenMemory()

        await PushRegistration(api: api, environment: .sandbox, memory: memory).register(token: Self.tokenA)
        await PushRegistration(api: api, environment: .production, memory: memory).register(token: Self.tokenA)

        #expect(sent.all.map { $0["push_environment"] } == ["sandbox", "production"])
    }

    @Test("the next launch with the same token sends nothing, and the memory holds no token")
    func nextLaunch() async throws {
        let sent = SentDevices()
        let api = FixtureAPI(onSend: sent.record).client
        let memory = InMemoryPushTokenMemory()

        await PushRegistration(api: api, environment: .sandbox, memory: memory).register(token: Self.tokenA)
        let relaunched = PushRegistration(api: api, environment: .sandbox, memory: memory)

        #expect(await relaunched.register(token: Self.tokenA))
        #expect(sent.all.count == 1)
        let digest = try #require(memory.digest())
        #expect(digest.contains("ab01ff10") == false)
    }

    @Test("a failed register records nothing, so the next one sends again")
    func failedRegister() async throws {
        let sent = SentDevices()
        let first = OSAllocatedUnfairLock(initialState: true)
        let api = FixtureAPI(
            onSend: sent.record,
            status: { id in
                guard id == Operations.UpdateCurrentDevice.id else { return nil }
                return first.withLock { isFirst in
                    defer { isFirst = false }
                    return isFirst ? 503 : nil
                }
            }
        ).client
        let push = PushRegistration(api: api, environment: .sandbox, memory: InMemoryPushTokenMemory())

        #expect(await push.register(token: Self.tokenA) == false)
        #expect(await push.register(token: Self.tokenA))
        #expect(sent.all.count == 2)
    }

    @Test("after a sign-out the next sign-in registers the same token again")
    func forgetRegistersAgain() async throws {
        let sent = SentDevices()
        let push = PushRegistration(
            api: FixtureAPI(onSend: sent.record).client,
            environment: .sandbox,
            memory: InMemoryPushTokenMemory()
        )

        await push.register(token: Self.tokenA)
        await push.forget()
        await push.register(token: Self.tokenA)

        #expect(sent.all.count == 2)
    }

    @Test("unregister clears the token on the server with an empty one")
    func unregister() async throws {
        let sent = SentDevices()
        let push = PushRegistration(
            api: FixtureAPI(onSend: sent.record).client,
            environment: .production,
            memory: InMemoryPushTokenMemory()
        )

        await push.register(token: Self.tokenA)
        #expect(await push.unregister())
        await push.register(token: Self.tokenA)

        #expect(sent.all.map { $0["push_token"] } == ["ab01ff10", "", "ab01ff10"])
        let cleared = try #require(sent.all.dropFirst().first)
        #expect(cleared["push_environment"] == nil)
    }

    @Test("unregister waits for a send on its way, so the clear lands last")
    func unregisterAfterSend() async throws {
        let sent = SentDevices()
        let gate = Gate()
        let held = AsyncStream<Void>.makeStream()
        let started = OSAllocatedUnfairLock(initialState: 0)
        let api = FixtureAPI(
            onSend: sent.record,
            onRequest: { id, _, _ in
                guard id == Operations.UpdateCurrentDevice.id else { return }
                started.withLock { $0 += 1 }
            },
            hold: { id in
                guard id == Operations.UpdateCurrentDevice.id, started.withLock({ $0 }) == 1 else { return }

                held.continuation.yield()
                await gate.wait()
            }
        ).client
        let memory = InMemoryPushTokenMemory()
        let push = PushRegistration(api: api, environment: .sandbox, memory: memory)

        async let first = push.register(token: Self.tokenA)
        for await _ in held.stream { break }
        async let cleared = push.unregister()
        // Time for a clear that does not wait to set out.
        for _ in 0..<100 { await Task.yield() }
        #expect(started.withLock { $0 } == 1, "the clear set out before the send landed")
        await gate.open()

        #expect(await first == false)
        #expect(await cleared)
        #expect(sent.all.map { $0["push_token"] } == ["ab01ff10", ""])
        #expect(memory.digest() == nil)
    }

    @Test("an answer that set out before a sign-out records nothing")
    func answerAfterSignOut() async throws {
        let sent = SentDevices()
        let gate = Gate()
        let held = AsyncStream<Void>.makeStream()
        let holdFirst = OSAllocatedUnfairLock(initialState: true)
        let api = FixtureAPI(
            onSend: sent.record,
            hold: { id in
                guard id == Operations.UpdateCurrentDevice.id, holdFirst.withLock({ isFirst in
                    defer { isFirst = false }
                    return isFirst
                }) else { return }

                held.continuation.yield()
                await gate.wait()
            }
        ).client
        let push = PushRegistration(api: api, environment: .sandbox, memory: InMemoryPushTokenMemory())

        async let first = push.register(token: Self.tokenA)
        for await _ in held.stream { break }
        await push.forget()
        await gate.open()

        #expect(await first == false)
        #expect(await push.register(token: Self.tokenA))
        #expect(sent.all.count == 2)
    }

    @Test("the same token again while its request is on its way sends nothing more")
    func sameTokenInFlight() async throws {
        let sent = SentDevices()
        let gate = Gate()
        let held = AsyncStream<Void>.makeStream()
        let holdFirst = OSAllocatedUnfairLock(initialState: true)
        let api = FixtureAPI(
            onSend: sent.record,
            hold: { id in
                // Only the first is held, so a second send fails fast.
                guard id == Operations.UpdateCurrentDevice.id, holdFirst.withLock({ isFirst in
                    defer { isFirst = false }
                    return isFirst
                }) else { return }

                held.continuation.yield()
                await gate.wait()
            }
        ).client
        let push = PushRegistration(api: api, environment: .sandbox, memory: InMemoryPushTokenMemory())

        async let first = push.register(token: Self.tokenA)
        for await _ in held.stream { break }
        #expect(await push.register(token: Self.tokenA) == false)
        await gate.open()

        #expect(await first)
        #expect(sent.all.count == 1)
    }

    @Test("an answer from before a sign-out leaves the next sign-in's send in flight")
    func oldAnswerKeepsNewSend() async throws {
        let sent = SentDevices()
        let gates = [Gate(), Gate()]
        let held = AsyncStream<Void>.makeStream()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let api = FixtureAPI(
            onSend: sent.record,
            hold: { id in
                guard id == Operations.UpdateCurrentDevice.id else { return }

                let call = calls.withLock { count in
                    defer { count += 1 }
                    return count
                }
                guard call < gates.count else { return }

                held.continuation.yield()
                await gates[call].wait()
            }
        ).client
        let push = PushRegistration(api: api, environment: .sandbox, memory: InMemoryPushTokenMemory())
        var holds = held.stream.makeAsyncIterator()

        async let first = push.register(token: Self.tokenA)
        _ = await holds.next()
        await push.forget()
        async let second = push.register(token: Self.tokenA)
        _ = await holds.next()
        await gates[0].open()
        #expect(await first == false)

        #expect(await push.register(token: Self.tokenA) == false, "the same token was sent again while in flight")
        await gates[1].open()
        #expect(await second)
        #expect(sent.all.count == 2)
    }

    @Test("an empty token or no client sends nothing")
    func nothingToSend() async throws {
        let sent = SentDevices()
        let withClient = PushRegistration(
            api: FixtureAPI(onSend: sent.record).client,
            environment: .sandbox,
            memory: InMemoryPushTokenMemory()
        )
        let withoutClient = PushRegistration(api: nil, environment: .sandbox, memory: InMemoryPushTokenMemory())

        #expect(await withClient.register(token: Data()) == false)
        #expect(await withoutClient.register(token: Self.tokenA) == false)
        #expect(await withoutClient.unregister() == false)
        #expect(sent.all.isEmpty)
    }

    @Test("a token is two lower-case hex digits per byte")
    func hex() {
        #expect(PushRegistration.hex(Data([0x00, 0x0A, 0xFF])) == "000aff")
    }
}
