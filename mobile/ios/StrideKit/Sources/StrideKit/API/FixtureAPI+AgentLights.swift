#if DEBUG
import Foundation

/// The agents list of the 1.1 board (W3438): one agent in each state its
/// pill can say, which the shared fixture's two agents never reach.
extension FixtureAPI {
    /// `listMyAgents` at 2026-11-20T09:15:00Z with an agent in every state, in
    /// the server's order: waiting for you, failed, silent, stuck with no
    /// live reporting, in Review, quiet, active and idle. With `activeWaits`,
    /// the active one has asked for a permission since, so it stands second,
    /// after the one that waits longer.
    public static func agentsInEveryLight(activeWaits: Bool = false) throws -> [String: Data] {
        try editing(Operations.ListMyAgents.id) { data in
            let asks: [String: Any] = ["kind": "permission", "started_at": "2026-11-20T09:14:40Z"]
            let turning = agent(
                "Claude on CI",
                task: heldTask(
                    "W2720",
                    "Send the welcome email",
                    signal: activeWaits ? "waiting_for_you" : "active",
                    at: "2026-11-20T09:14:20Z",
                    waiting: activeWaits ? asks : nil
                )
            )
            let waiting = agent(
                "Claude",
                task: heldTask(
                    "W2711",
                    "Add the member table",
                    signal: "waiting_for_you",
                    at: "2026-11-20T09:12:00Z",
                    waiting: ["kind": "question", "started_at": "2026-11-20T09:10:00Z"]
                )
            )
            let others = [
                agent(
                    "Codex",
                    task: heldTask("W2706", "Sign the audit log", signal: "failed", at: "2026-11-20T09:13:00Z", failedHook: "after_doing")
                ),
                agent(
                    "Cursor",
                    stuck: true,
                    task: heldTask("W2718", "Filter invoices by country", signal: "silent", at: "2026-11-20T08:30:00Z")
                ),
                agent("Aider", stuck: true, isLive: false, task: heldTask("W2690", "Import the price list", signal: nil, at: nil)),
                agent(
                    "Claude reports",
                    status: "waiting",
                    task: heldTask("W2701", "Show the seat count", column: "review", signal: "quiet", at: "2026-11-20T08:40:00Z")
                ),
                agent("Codex nightly", task: heldTask("W2715", "Check every price rule", signal: "quiet", at: "2026-11-20T09:06:00Z")),
            ]
            let idle = agent("Aider tests", status: "idle", isLive: false, task: nil)

            data["agents"] = activeWaits ? [waiting, turning] + others + [idle] : [waiting] + others + [turning, idle]
        }
    }

    private static func agent(
        _ name: String,
        status: String = "working",
        stuck: Bool = false,
        isLive: Bool = true,
        task: [String: Any]?
    ) -> [String: Any] {
        [
            "name": name,
            "owner": NSNull(),
            "status": status,
            "stuck": stuck,
            "signal": task?["signal"] ?? NSNull(),
            "live_reporting": isLive,
            "dormant": false,
            "last_active_at": task?["last_signal_at"] as? String ?? "2026-11-20T06:15:00Z",
            "idle_until": NSNull(),
            "current_task": NSNull(),
            "current_tasks": task.map { [$0] } ?? [],
            "today": 1,
            "last_7d": 4,
            "via": [String](),
            "between_tasks": [String](),
        ]
    }

    private static func heldTask(
        _ identifier: String,
        _ title: String,
        column: String = "doing",
        signal: String?,
        at lastSignalAt: String?,
        failedHook: String? = nil,
        waiting: [String: Any]? = nil
    ) -> [String: Any] {
        [
            "identifier": identifier,
            "title": title,
            "column": column,
            "claimed_at": "2026-11-20T08:00:00Z",
            "via": NSNull(),
            "step": "implementation",
            "step_started_at": "2026-11-20T08:20:00Z",
            "signal": signal ?? NSNull(),
            "last_signal_at": lastSignalAt ?? NSNull(),
            "failed_hook": failedHook ?? NSNull(),
            "waiting": waiting ?? NSNull(),
        ]
    }
}
#endif
