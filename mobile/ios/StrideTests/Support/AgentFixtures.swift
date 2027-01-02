import Foundation
import Testing

@testable import Stride
@testable import StrideKit

/// The `listMyAgents` answer with the agents a test names, as the server sends
/// them at `moment`: two minutes to Quiet, thirty to Silent.
@MainActor
enum AgentFixtures {
    typealias Answer = Components.Schemas.MeAgents

    /// 2026-11-20T09:15:00Z, a minute after the shared fixture's last signal.
    nonisolated static let moment = Date(timeIntervalSince1970: 1_795_166_100)
    private static let quietMinutes = 2
    private static let silentMinutes = 30

    /// A task an agent holds, whose last signal came `silence` seconds before
    /// `moment`, or never, and whose step started `startedAgo` seconds before.
    static func task(
        _ signal: String?,
        silence: TimeInterval? = nil,
        in column: String = "doing",
        named identifier: String = "W2711",
        id: Int? = nil,
        step: String? = "implementation",
        startedAgo: TimeInterval? = 3600,
        failedHook: String? = nil
    ) -> [String: Any] {
        [
            "id": id ?? NSNull(),
            "board_id": id == nil ? NSNull() : 55,
            "identifier": identifier,
            "title": "Task \(identifier)",
            "column": column,
            "claimed_at": stamp(startedAgo),
            "via": NSNull(),
            "step": step ?? NSNull(),
            "step_started_at": stamp(startedAgo),
            "signal": signal ?? NSNull(),
            "last_signal_at": stamp(silence),
            "failed_hook": failedHook ?? NSNull(),
            "waiting": NSNull(),
        ]
    }

    static func agent(
        _ name: String = "Claude",
        status: String = "working",
        owner: Int? = nil,
        stuck: Bool = false,
        isLive: Bool = true,
        idleUntil: String? = nil,
        tasks: [[String: Any]] = [],
        between sessions: [[String: Any]] = []
    ) -> [String: Any] {
        [
            "name": name,
            "owner": owner.map { ["id": $0, "name": "Person \($0)"] as [String: Any] } ?? NSNull(),
            "status": status,
            "stuck": stuck,
            "signal": tasks.first?["signal"] ?? NSNull(),
            "live_reporting": isLive,
            "dormant": false,
            "last_active_at": tasks.first?["last_signal_at"] ?? NSNull(),
            "idle_until": idleUntil ?? NSNull(),
            "current_task": NSNull(),
            "current_tasks": tasks,
            "today": 0,
            "last_7d": 0,
            "via": [String](),
            "between_tasks": sessions,
        ]
    }

    /// A session between tasks, whose last signal came `silence` seconds
    /// before `moment`.
    static func session(_ activity: String? = nil, silence: TimeInterval = 20) -> [String: Any] {
        ["activity": activity ?? NSNull(), "last_signal_at": stamp(silence)]
    }

    /// One agent with one task in Doing.
    static func working(_ signal: String, silence: TimeInterval, named name: String = "Claude") -> [String: Any] {
        agent(name, tasks: [task(signal, silence: silence)])
    }

    /// An idle agent, listed until `seconds` after `moment`.
    static func idle(_ name: String, owner: Int? = nil, until seconds: TimeInterval) -> [String: Any] {
        agent(name, status: "idle", owner: owner, isLive: false, idleUntil: moment.addingTimeInterval(seconds).formatted(.iso8601))
    }

    /// A goal the list holds: one an agent works on, or, with `hookFailed`,
    /// one whose after-goal step failed.
    static func goal(_ id: Int, status: String, hookFailed: Bool = false) -> [String: Any] {
        [
            "id": id,
            "identifier": "G\(id)",
            "title": "Goal \(id)",
            "status": status,
            "board_id": 55,
            "counts": ["total": 2, "completed": 2, "doing": 0, "review": 0, "blocked": 0],
            "hook_failed": hookFailed,
        ]
    }

    /// The answer's body. Without `idleHours` it says none, as one from
    /// before version 1.1 does.
    static func data(_ agents: [[String: Any]], idleHours: Int? = 24, goals: [[String: Any]] = []) throws -> Data {
        var body: [String: Any] = [
            "agents": agents,
            "goals": goals,
            "signal_minutes": ["quiet": quietMinutes, "silent": silentMinutes],
        ]
        body["idle_hours"] = idleHours
        return try JSONSerialization.data(withJSONObject: ["data": body])
    }

    /// The answer as the client reads it.
    static func answer(_ agents: [[String: Any]], idleHours: Int? = 24) async throws -> Answer {
        try await decoded(data(agents, idleHours: idleHours))
    }

    static func decoded(_ data: Data) async throws -> Answer {
        let api = FixtureAPI(replacing: [Operations.ListMyAgents.id: data]).client
        return try await api.listMyAgents().ok.body.json.data
    }

    private static func stamp(_ ago: TimeInterval?) -> Any {
        guard let ago else { return NSNull() }

        return moment.addingTimeInterval(-ago).formatted(.iso8601)
    }
}
