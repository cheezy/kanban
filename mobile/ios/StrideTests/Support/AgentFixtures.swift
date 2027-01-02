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
        stuck: Bool = false,
        isLive: Bool = true,
        tasks: [[String: Any]] = [],
        between sessions: [[String: Any]] = []
    ) -> [String: Any] {
        [
            "name": name,
            "owner": NSNull(),
            "status": status,
            "stuck": stuck,
            "signal": tasks.first?["signal"] ?? NSNull(),
            "live_reporting": isLive,
            "dormant": false,
            "last_active_at": tasks.first?["last_signal_at"] ?? NSNull(),
            "idle_until": NSNull(),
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

    /// The answer's body.
    static func data(_ agents: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "data": [
                "agents": agents,
                "goals": [String](),
                "idle_hours": 24,
                "signal_minutes": ["quiet": quietMinutes, "silent": silentMinutes],
            ] as [String: Any],
        ])
    }

    /// The answer as the client reads it.
    static func answer(_ agents: [[String: Any]]) async throws -> Answer {
        try await decoded(data(agents))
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
