import Foundation
import StrideKit

/// One answer of the agents list and the moment it was true, which together
/// say how each light has aged since.
///
/// The answer does not say what time the server had, so the moment is the
/// phone's own time of receipt, held between what the answer proves: no
/// earlier than its newest time, and no later than the limits its lights had
/// not passed. A phone whose clock is an hour out then still draws a fresh
/// answer as the server sent it, and from there only the time that passes on
/// the phone counts. Only a light's limit holds a clock that runs ahead: in
/// an answer with idle agents alone nothing does, so a phone an hour ahead
/// puts them under their line an hour early.
struct AgentRoster: Sendable {
    private typealias HeldTask = Components.Schemas.MeAgentHeldTask

    private let answer: Components.Schemas.MeAgents
    private let receivedAt: Date
    /// The server's time at `receivedAt`, as near as the answer tells it.
    private let moment: Date
    /// The answer comes from the cache, so nothing in it is going on now.
    private let isSaved: Bool

    init(_ answer: Components.Schemas.MeAgents, receivedAt: Date, isSaved: Bool = false) {
        self.answer = answer
        self.receivedAt = receivedAt
        self.isSaved = isSaved
        moment = Self.moment(of: answer, receivedAt: receivedAt)
    }

    /// The rows at `date` on the phone's clock, in the server's order, an
    /// agent's sessions between tasks right after it. An agent that turned
    /// Silent since the answer stands with the silent ones, where the
    /// server's next answer will have it.
    func rows(at date: Date) -> [AgentRow] {
        let entries = answer.agents.map { agent in
            Entry(
                agent: agent,
                rank: Rank(agent, signal: light(of: agent)),
                light: light(of: agent, at: date),
                sentStart: startedAt(agent),
                startedAt: startedAt(agent, at: date)
            )
        }
        var inOrder = entries.filter { !$0.hasMoved }

        for var entry in entries where entry.hasMoved {
            entry.rank = .silent
            let index = inOrder.firstIndex { $0.rank > .silent || ($0.rank == .silent && entry.startedBefore($0)) }
            inOrder.insert(entry, at: index ?? inOrder.endIndex)
        }

        let clockOffset = receivedAt.timeIntervalSince(moment)
        // A list an older version saved says no hours, so nothing folds.
        let foldsIdle = idleHours != nil
        return inOrder.flatMap {
            AgentRow.rows(of: $0.agent, signal: $0.light, clockOffset: clockOffset, foldsIdle: foldsIdle)
        }
    }

    /// The hours the server lists an idle agent for, which the line names.
    var idleHours: Int? { answer.idleHours }

    /// Whether any row's light at `date` is worse than the server sent it.
    func hasAged(at date: Date) -> Bool {
        answer.agents.contains { light(of: $0, at: date) != light(of: $0) }
    }

    // MARK: The light

    /// The agent's light, the worst its tasks send, as the server sent it,
    /// or aged to `date`. A task in Review counts only while it failed or
    /// waits for the person: a heartbeat it stopped sending there is no news,
    /// and its row says Review.
    private func light(of agent: Components.Schemas.MeAgent, at date: Date? = nil) -> AgentSignal? {
        agent.currentTasks.compactMap { task -> AgentSignal? in
            guard let sent = AgentSignal(task), task.isInDoing || sent >= .failed else { return nil }
            guard let date else { return sent }

            return aged(sent, of: task, at: date)
        }
        .max()
    }

    private func aged(_ sent: AgentSignal, of task: HeldTask, at date: Date) -> AgentSignal {
        let now = moment.addingTimeInterval(date.timeIntervalSince(receivedAt))
        let signal = sent.aged(since: task.lastSignalAt, limits: answer.signalMinutes, at: now)

        return isSaved ? max(signal, .quiet) : signal
    }

    // MARK: The server's time

    private static func moment(of answer: Components.Schemas.MeAgents, receivedAt: Date) -> Date {
        let tasks = answer.agents.flatMap(\.currentTasks)
        let proven = answer.agents.flatMap { [$0.lastActiveAt] + $0.betweenTasks.map(\.lastSignalAt) }
            + tasks.flatMap { [$0.claimedAt, $0.stepStartedAt, $0.lastSignalAt, $0.waiting?.startedAt] }
            + tasks.map { $0.limitReached(answer.signalMinutes) }
        let limits = tasks.compactMap { $0.nextLimit(answer.signalMinutes) }

        // The limits win, so no answer is drawn worse than it was sent, even
        // one with a time from after it.
        let earliest = proven.compactMap(\.self).max().map { max($0, receivedAt) } ?? receivedAt
        return limits.min().map { min($0, earliest) } ?? earliest
    }

    // MARK: The order

    /// Where the server's order puts a row, as far as a row can move past it.
    private enum Rank: Comparable {
        case waitingForYou
        case failed
        case silent
        case others

        init(_ agent: Components.Schemas.MeAgent, signal: AgentSignal?) {
            if signal == .waitingForYou {
                self = .waitingForYou
            } else if signal == .failed || agent.currentTasks.contains(where: { $0.failedHook != nil }) {
                self = .failed
            } else if signal == .silent || agent.stuck {
                self = .silent
            } else {
                self = .others
            }
        }
    }

    private struct Entry {
        let agent: Components.Schemas.MeAgent
        /// Its place in the answer, before any ageing.
        var rank: Rank
        let light: AgentSignal?
        let sentStart: TimeInterval
        let startedAt: TimeInterval

        /// The light aged to Silent from below the silent rows, or a row sent
        /// among them has another, older task that did.
        var hasMoved: Bool {
            switch rank {
            case .waitingForYou, .failed: false
            case .silent: startedAt != sentStart
            case .others: light == .silent
            }
        }

        /// The silent rows stand by when their work started, the longest
        /// first and one that never said last, then by name.
        func startedBefore(_ other: Entry) -> Bool {
            guard startedAt == other.startedAt else { return startedAt < other.startedAt }

            return agent.name < other.agent.name
        }
    }

    /// The second the oldest of the agent's stalled tasks started, as the
    /// server sent them or aged to `date`: one that is Silent, and one that
    /// sends no signal when the server says the agent is stuck.
    private func startedAt(_ agent: Components.Schemas.MeAgent, at date: Date? = nil) -> TimeInterval {
        let doing = agent.currentTasks.filter(\.isInDoing)
        let stalled = doing.filter { task in
            guard let sent = AgentSignal(task) else { return agent.stuck }
            guard let date else { return sent == .silent }

            return aged(sent, of: task, at: date) == .silent
        }
        let starts = (stalled.isEmpty ? doing : stalled).compactMap { $0.stepStartedAt ?? $0.claimedAt }

        return starts.map { $0.timeIntervalSince1970.rounded(.down) }.min() ?? .infinity
    }
}

extension Components.Schemas.MeAgentHeldTask {
    var isInDoing: Bool { column.value1 == .doing }

    /// The limit its light had passed when the server sent it.
    fileprivate func limitReached(_ limits: Components.Schemas.MeAgentSignalMinutes?) -> Date? {
        guard let limits else { return nil }

        switch AgentSignal(self) {
        case .quiet: return lastSignalAt?.addingTimeInterval(limits.quietAfter)
        case .silent: return lastSignalAt?.addingTimeInterval(limits.silentAfter)
        case .active, .failed, .waitingForYou, nil: return nil
        }
    }

    /// The limit its light had not passed yet. A task in Review never turns
    /// Silent, so a quiet one there says nothing.
    fileprivate func nextLimit(_ limits: Components.Schemas.MeAgentSignalMinutes?) -> Date? {
        guard let limits else { return nil }

        switch AgentSignal(self) {
        case .active: return lastSignalAt?.addingTimeInterval(limits.quietAfter)
        case .quiet where isInDoing: return lastSignalAt?.addingTimeInterval(limits.silentAfter)
        case .quiet, .silent, .failed, .waitingForYou, nil: return nil
        }
    }
}
