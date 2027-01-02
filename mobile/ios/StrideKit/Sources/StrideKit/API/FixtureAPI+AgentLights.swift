#if DEBUG
import Foundation

/// The agents lists of the 1.1 boards: one agent in each state its pill can
/// say (W3438, W3458), one at each kind of step (W3459), and idle agents not
/// seen for a day (W3366), which the shared fixture's two agents never reach.
extension FixtureAPI {
    /// `listMyAgents` at 2026-11-20T09:15:00Z with an agent in every state, in
    /// the server's order: waiting for you, failed with a second session
    /// between tasks, silent, stuck with no live reporting, in Review, quiet
    /// with a second task in Review, active and idle. With `activeWaits`, the
    /// active one has run its tests since and asked for a permission there,
    /// so it stands second, after the one that waits longer, and the idle one
    /// runs a hook between tasks.
    public static func agentsInEveryLight(activeWaits: Bool = false) throws -> [String: Data] {
        try editing(Operations.ListMyAgents.id) { data in
            let asks: [String: Any] = ["kind": "permission", "started_at": "2026-11-20T09:14:40Z"]
            let turning = agent(
                "Claude on CI",
                tasks: [
                    heldTask(
                        "W2720",
                        "Send the welcome email",
                        step: activeWaits ? "after_doing" : "implementation",
                        signal: activeWaits ? "waiting_for_you" : "active",
                        at: "2026-11-20T09:14:20Z",
                        waiting: activeWaits ? asks : nil
                    ),
                ]
            )
            let waiting = agent(
                "Claude",
                tasks: [
                    heldTask(
                        "W2711",
                        "Add the member table",
                        signal: "waiting_for_you",
                        at: "2026-11-20T09:12:00Z",
                        waiting: ["kind": "question", "started_at": "2026-11-20T09:10:00Z"]
                    ),
                ]
            )
            let others = [
                agent(
                    "Codex",
                    tasks: [
                        heldTask("W2706", "Sign the audit log", signal: "failed", at: "2026-11-20T09:13:00Z", failedHook: "after_doing"),
                    ],
                    between: [["activity": "after_goal", "last_signal_at": "2026-11-20T09:14:50Z"]]
                ),
                agent("Cursor", stuck: true, tasks: [
                    heldTask("W2718", "Filter invoices by country", signal: "silent", at: "2026-11-20T08:30:00Z"),
                ]),
                agent("Aider", stuck: true, isLive: false, tasks: [heldTask("W2690", "Import the price list", signal: nil, at: nil)]),
                // The task `getMyTask` answers with, so a tap opens it.
                agent("Claude reports", status: "waiting", tasks: [
                    heldTask("W2701", "Add the member table", id: 4812, column: "review", signal: "quiet", at: "2026-11-20T08:40:00Z"),
                ]),
                agent("Codex nightly", tasks: [
                    heldTask("W2715", "Check every price rule", signal: "quiet", at: "2026-11-20T09:06:00Z"),
                    heldTask("W2699", "List the price rules", column: "review", signal: "quiet", at: "2026-11-20T08:10:00Z"),
                ]),
            ]
            let idle = agent(
                "Aider tests",
                status: "idle",
                isLive: false,
                between: activeWaits ? [["activity": "after_review", "last_signal_at": "2026-11-20T09:14:50Z"]] : []
            )

            data["agents"] = activeWaits ? [waiting, turning] + others + [idle] : [waiting] + others + [turning, idle]
        }
    }

    /// `listMyAgents` at 2026-11-20T09:15:00Z with an agent at each kind of
    /// step: a step 8 minutes in beside a task in Review, a step this build
    /// does not know 75 minutes in, a failed hook, no live reporting, no step
    /// yet, and a session between tasks.
    public static func agentsAtEachStep() throws -> [String: Data] {
        try editing(Operations.ListMyAgents.id) { data in
            data["agents"] = [
                agent("Codex", tasks: [
                    heldTask("W2706", "Sign the audit log", signal: "failed", at: "2026-11-20T09:13:00Z", failedHook: "after_doing"),
                ]),
                agent("Claude", tasks: [
                    heldTask("W2711", "Add the member table", since: "2026-11-20T09:07:00Z", signal: "active", at: "2026-11-20T09:14:55Z"),
                    heldTask("W2709", "Show the seat count", column: "review", signal: "quiet", at: "2026-11-20T08:40:00Z"),
                ]),
                agent("Codex nightly", tasks: [
                    heldTask(
                        "W2715",
                        "Check every price rule",
                        step: "price_rule_regression_suite",
                        since: "2026-11-20T08:00:00Z",
                        signal: "active",
                        at: "2026-11-20T09:14:55Z"
                    ),
                ]),
                agent("Aider", isLive: false, tasks: [heldTask("W2690", "Import the price list", signal: nil, at: nil)]),
                agent("Claude on CI", tasks: [
                    heldTask("W2720", "Send the welcome email", step: nil, signal: "active", at: "2026-11-20T09:14:55Z"),
                ]),
                agent("Aider tests", status: "idle", between: [
                    ["activity": "after_review", "last_signal_at": "2026-11-20T09:14:50Z"],
                ]),
            ]
        }
    }

    /// `listMyAgents` at 2026-11-20T09:15:00Z with a busy agent, one idle
    /// since this morning, and three the server no longer counts as current
    /// (W3366): two people's agents with one name, and one whose last
    /// activity nobody knows, which the server sends with the first second of
    /// 1970. Its goals are every goal the Goals side lists, the completed one
    /// with its after-goal step failed (D636). With `onlyOlder`, those three
    /// agents alone and no goal.
    public static func agentsWithOlder(onlyOlder: Bool = false) throws -> [String: Data] {
        let goals = onlyOlder ? [] : try listedGoals(.open) + listedGoals(.done, hookFailed: true)
        return try editing(Operations.ListMyAgents.id) { data in
            let current = [
                agent("Claude", tasks: [
                    heldTask("W2711", "Add the member table", signal: "active", at: "2026-11-20T09:14:20Z"),
                ]),
                agent("Codex", status: "idle", idleUntil: "2026-11-21T06:15:00Z"),
            ]
            let older = [
                agent(
                    "Aider tests",
                    owner: (12, "Sam Rivera"),
                    status: "idle",
                    lastActiveAt: "2026-11-18T14:20:00Z",
                    idleUntil: "2026-11-19T14:20:00Z"
                ),
                agent(
                    "Aider tests",
                    owner: (13, "Ana Costa"),
                    status: "idle",
                    lastActiveAt: "2026-11-17T08:05:00Z",
                    idleUntil: "2026-11-18T08:05:00Z"
                ),
                agent("Cursor", status: "idle", lastActiveAt: nil, idleUntil: "1970-01-01T00:00:00Z"),
            ]

            data["agents"] = onlyOlder ? older : current + older
            data["goals"] = goals
        }
    }

    /// The goals `goalList` answers `filter` with, as `listMyAgents` sends
    /// them, each with its after-goal step failed when `hookFailed` says so.
    private static func listedGoals(
        _ filter: Operations.ListMyGoals.Input.Query.FilterPayload,
        hookFailed: Bool = false
    ) throws -> [[String: Any]] {
        let answer = try JSONSerialization.jsonObject(with: goalList(filter)) as? [String: [String: Any]]
        let goals = answer?["data"]?["goals"] as? [[String: Any]] ?? []
        return goals.map { listed in
            var goal = listed
            goal["board_id"] = (listed["board"] as? [String: Any])?["id"]
            if hookFailed { goal["hook_failed"] = true }
            return goal
        }
    }

    private static func agent(
        _ name: String,
        owner: (id: Int, name: String)? = nil,
        status: String = "working",
        stuck: Bool = false,
        isLive: Bool = true,
        lastActiveAt: String? = "2026-11-20T06:15:00Z",
        idleUntil: String? = nil,
        tasks: [[String: Any]] = [],
        between sessions: [[String: Any]] = []
    ) -> [String: Any] {
        [
            "name": name,
            "owner": owner.map { ["id": $0.id, "name": $0.name] as [String: Any] } ?? NSNull(),
            "status": status,
            "stuck": stuck,
            "signal": tasks.first?["signal"] ?? NSNull(),
            "live_reporting": isLive,
            "dormant": false,
            "last_active_at": tasks.first?["last_signal_at"] as? String ?? lastActiveAt ?? NSNull(),
            "idle_until": idleUntil ?? NSNull(),
            "current_task": NSNull(),
            "current_tasks": tasks,
            "today": 1,
            "last_7d": 4,
            "via": [String](),
            "between_tasks": sessions,
        ]
    }

    /// A task on the fixtures' board 55, by the number in its identifier
    /// unless `id` says another.
    private static func heldTask(
        _ identifier: String,
        _ title: String,
        id: Int? = nil,
        column: String = "doing",
        step: String? = "implementation",
        since stepStartedAt: String = "2026-11-20T08:20:00Z",
        signal: String?,
        at lastSignalAt: String?,
        failedHook: String? = nil,
        waiting: [String: Any]? = nil
    ) -> [String: Any] {
        [
            "id": (id ?? Int(identifier.dropFirst())) as Any? ?? NSNull(),
            "board_id": 55,
            "identifier": identifier,
            "title": title,
            "column": column,
            "claimed_at": "2026-11-20T08:00:00Z",
            "via": NSNull(),
            "step": step ?? NSNull(),
            "step_started_at": step == nil ? NSNull() : stepStartedAt,
            "signal": signal ?? NSNull(),
            "last_signal_at": lastSignalAt ?? NSNull(),
            "failed_hook": failedHook ?? NSNull(),
            "waiting": waiting ?? NSNull(),
        ]
    }
}
#endif
