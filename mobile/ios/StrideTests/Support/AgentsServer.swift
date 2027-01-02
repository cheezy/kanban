import Foundation
import os

@testable import Stride
@testable import StrideKit

/// Answers `listMyAgents` with the agents a test last gave it, counts how
/// often it was asked, and keeps the one clock the model reads, so a test
/// moves the time on by hand.
final class AgentsServer: Sendable {
    private struct State {
        var body: Data
        var asks = 0
        var isReachable = true
        var holdsNext = false
        var failsCancelled = false
        var now = AgentFixtures.moment
    }

    /// Holds the ask after `holdNext()` until the test opens it.
    let gate = RequestGate()
    private let state: OSAllocatedUnfairLock<State>

    @MainActor
    init(_ agents: [[String: Any]], idleHours: Int? = 24, goals: [[String: Any]] = []) throws {
        let body = try AgentFixtures.data(agents, idleHours: idleHours, goals: goals)
        state = OSAllocatedUnfairLock(initialState: State(body: body))
    }

    var asks: Int { state.withLock { $0.asks } }
    var now: Date { state.withLock { $0.now } }

    /// What the server answers from now on.
    @MainActor
    func set(_ agents: [[String: Any]]) throws {
        let body = try AgentFixtures.data(agents)
        state.withLock { $0.body = body }
    }

    /// Seconds after the first answer's moment.
    func pass(to seconds: TimeInterval) {
        state.withLock { $0.now = AgentFixtures.moment.addingTimeInterval(seconds) }
    }

    func set(reachable: Bool) {
        state.withLock { $0.isReachable = reachable }
    }

    func holdNext() {
        state.withLock { $0.holdsNext = true }
    }

    /// From now on an ask whose task was cancelled fails, as `URLSession`'s
    /// does.
    func failCancelled() {
        state.withLock { $0.failsCancelled = true }
    }

    @MainActor
    func model(
        cache: Cache? = nil,
        live: (any LiveUpdating)? = nil,
        connectivity: Connectivity = ConnectivitySwitch(online: true).connectivity
    ) -> AgentsModel {
        let asked: @Sendable (String) -> Bool = { $0 == Operations.ListMyAgents.id }
        let api = FixtureAPI(
            isOffline: { [state] in
                let isCancelled = Task.isCancelled
                return state.withLock { !$0.isReachable || ($0.failsCancelled && isCancelled) }
            },
            answering: { [state] id in asked(id) ? state.withLock { $0.body } : nil },
            onRequest: { [state] id, _, _ in
                if asked(id) { state.withLock { $0.asks += 1 } }
            },
            hold: { [state, gate] id in
                let isHeld = asked(id) && state.withLock { state in
                    defer { state.holdsNext = false }
                    return state.holdsNext
                }
                if isHeld { await gate.wait() }
            }
        )

        return AgentsModel(api: api.client, cache: cache, live: live, connectivity: connectivity, now: { self.now })
    }
}
