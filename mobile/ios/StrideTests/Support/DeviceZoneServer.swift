import Foundation
import os

@testable import StrideKit

/// A device whose time zone a test changes, and a stand-in server that hears
/// each device update, can be taken offline or refuse, and can hold the next
/// update on its way.
final class DeviceZoneServer: Sendable {
    private struct Held {
        var zone: String
        var isOffline = false
        var status: Int?
        /// Every device update that set out, one lost on the way included.
        var bodies: [[String: String]] = []
        /// How many times the targets were asked for.
        var targetReads = 0
        /// Holds the next device updates, one each, in order.
        var gates: [RequestGate] = []
    }

    private let held: OSAllocatedUnfairLock<Held>

    init(zone: String) {
        held = OSAllocatedUnfairLock(initialState: Held(zone: zone))
    }

    /// The body of each device update that set out, in order.
    var bodies: [[String: String]] { held.withLock { $0.bodies } }

    /// The zone of each device update that set out, in order.
    var zones: [String?] { bodies.map { $0["time_zone"] } }

    /// How many times the app asked for the targets, whose statuses and
    /// estimates the server works out in the device's zone.
    var targetReads: Int { held.withLock { $0.targetReads } }

    /// Moves the device to another zone, as iOS Settings or a flight does.
    func move(to zone: String) {
        held.withLock { $0.zone = zone }
    }

    func setOffline(_ isOffline: Bool) {
        held.withLock { $0.isOffline = isOffline }
    }

    /// Answers the next device updates with `status`, or as the fixture does.
    func answer(status: Int?) {
        held.withLock { $0.status = status }
    }

    /// Holds the next device update until the test opens the gate returned.
    func holdNextUpdate() -> RequestGate {
        let gate = RequestGate()
        held.withLock { $0.gates.append(gate) }
        return gate
    }

    /// The device's zone sender, with `memory` as what an earlier start left.
    func deviceZone(memory: any DeviceZoneMemory) -> DeviceZone {
        DeviceZone(api: api, memory: memory, current: { [held] in held.withLock { $0.zone } })
    }

    var api: any StrideAPI {
        let held = held
        return FixtureAPI(
            isOffline: { held.withLock { $0.isOffline } },
            status: { id in id == Operations.UpdateCurrentDevice.id ? held.withLock { $0.status } : nil },
            onRequest: { id, _, body in
                if id == Operations.ListMyTargets.id { held.withLock { $0.targetReads += 1 } }
                guard id == Operations.UpdateCurrentDevice.id else { return }

                let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]
                held.withLock { $0.bodies.append(json ?? [:]) }
            },
            hold: { id in
                guard id == Operations.UpdateCurrentDevice.id else { return }

                let gate = held.withLock { $0.gates.isEmpty ? nil : $0.gates.removeFirst() }
                await gate?.wait()
            }
        ).client
    }
}
