import Foundation
import StrideKit

/// One row of the Working now list: an agent with every task it holds, or
/// one of its sessions between tasks. It has the avatar, the pill, the lines
/// and when it was last active. The names and the tasks come from the
/// server, the tasks always from `current_tasks`, so a line `current_task`
/// was worded for version 1.0 with is never shown beside the light.
struct AgentRow: Identifiable, Hashable, Sendable {
    let id: String
    /// The agent the row is about: the owner and the name, since two people's
    /// agents can share a name. An agent's rows share it.
    let agentID: String
    let avatar: AgentAvatarContent
    let chip: AgentChip
    /// Working, waiting on a review, or between tasks: what counts as busy.
    let isBusy: Bool
    /// The tasks the agent holds, in the server's order.
    let lines: [AgentTaskLine]
    /// What a session between tasks runs, when it says.
    let running: AgentStepChip?
    /// On the phone's clock, as a step's start is.
    let lastActiveAt: Date?
    /// The moment an idle agent leaves Working now for the list under its
    /// line, on the phone's clock too: the second after the `idle_until` the
    /// server sent, as the web leaves it. Nil while the row always shows.
    let foldsAt: Date?

    /// Its open work waits in Review, and the server named no task.
    private let waitsUnnamed: Bool

    /// The agent's rows: its own, then one for each session between tasks. An
    /// agent with a session and no task has no row of its own, which would
    /// say it is idle. `signal` is the agent's light now, nil for none, and
    /// `clockOffset` how far the phone's clock is ahead of the server's
    /// (`AgentRoster`). `foldsIdle` says the answer can word the line an idle
    /// agent goes under.
    static func rows(
        of agent: Components.Schemas.MeAgent,
        signal: AgentSignal?,
        clockOffset: TimeInterval,
        foldsIdle: Bool
    ) -> [AgentRow] {
        let sessions = agent.betweenTasks.enumerated().map { AgentRow(agent, session: $1, at: $0, clockOffset: clockOffset) }
        guard sessions.isEmpty || !agent.currentTasks.isEmpty else { return sessions }

        return [AgentRow(agent, signal: signal, clockOffset: clockOffset, foldsIdle: foldsIdle)] + sessions
    }

    private init(
        _ agent: Components.Schemas.MeAgent,
        signal: AgentSignal?,
        clockOffset: TimeInterval,
        foldsIdle: Bool
    ) {
        id = agent.rowID
        agentID = agent.rowID
        avatar = AgentAvatarContent(name: agent.name)
        chip = AgentChip(agent, signal: signal)
        lines = agent.currentTasks.map {
            AgentTaskLine($0, isReporting: agent.liveReporting != false, clockOffset: clockOffset)
        }
        running = nil
        isBusy = agent.status.value1 == .waiting || agent.status.value1 == .working
        waitsUnnamed = agent.status.value1 == .waiting && agent.currentTasks.isEmpty
        lastActiveAt = agent.lastActiveAt?.addingTimeInterval(clockOffset)
        foldsAt = agent.idleUntil.flatMap { until in
            guard foldsIdle else { return nil }

            // Whole seconds, as the server compares them.
            return Date(timeIntervalSince1970: until.timeIntervalSince1970.rounded(.down) + 1)
                .addingTimeInterval(clockOffset)
        }
    }

    private init(
        _ agent: Components.Schemas.MeAgent,
        session: Components.Schemas.MeAgentBetweenTask,
        at index: Int,
        clockOffset: TimeInterval
    ) {
        id = "between-\(index)/\(agent.rowID)"
        agentID = agent.rowID
        avatar = AgentAvatarContent(name: agent.name)
        chip = .between
        lines = []
        running = session.activity.flatMap { $0.isEmpty ? nil : .running($0) }
        isBusy = true
        waitsUnnamed = false
        lastActiveAt = session.lastSignalAt.addingTimeInterval(clockOffset)
        foldsAt = nil
    }

    /// Whether the agent has been idle past the time the server gave it, so
    /// it stands under the line at `date` and not in Working now.
    func isOlder(at date: Date) -> Bool { foldsAt.map { date >= $0 } ?? false }

    /// The lines that open a task.
    var opening: [AgentTaskLine] { lines.filter { $0.route != nil } }

    /// What activating the whole row opens: its first task that opens.
    var route: AppRoute? { opening.first?.route }

    var opensATask: Bool { route != nil }

    /// What Voice Control calls the row: the agent's name, or the task that
    /// activating the row opens. The whole sentence would change each minute.
    var inputNames: [String] { [avatar.name] + opening.prefix(1).map(\.identifier) }

    /// What the row says with no task and no session: that it waits for a
    /// review. Nil otherwise, as an idle agent's last activity says enough.
    func note(in locale: Locale) -> String? {
        waitsUnnamed ? LocalizedStringResource.agentWaitingReview.resolved(in: locale) : nil
    }

    /// The whole row as one sentence for VoiceOver: the agent, its state,
    /// each task with its step and time, and when it was last active.
    func spoken(in locale: Locale, now: Date) -> String {
        let name = avatar.name
        let state = chip.label.resolved(in: locale)
        let activity = activity(in: locale, now: now)
        guard let work = work(in: locale, now: now) else {
            return LocalizedStringResource.agentSpokenRowIdle(name: name, state: state, activity: activity)
                .resolved(in: locale)
        }

        return LocalizedStringResource.agentSpokenRow(name: name, state: state, work: work, activity: activity)
            .resolved(in: locale)
    }

    private func work(in locale: Locale, now: Date) -> String? {
        guard !lines.isEmpty else { return running?.spoken(in: locale, now: now) ?? note(in: locale) }

        return lines
            .map { $0.spoken(in: locale, now: now) }
            .formatted(.list(type: .and, width: .narrow).locale(locale))
    }

    /// "Last active 22 minutes ago", or that it has done nothing yet. A time
    /// after `now`, from a clock running ahead, reads as now.
    func activity(in locale: Locale, now: Date) -> String {
        guard let lastActiveAt else { return LocalizedStringResource.agentNoActivity.resolved(in: locale) }

        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        let time = formatter.localizedString(for: min(lastActiveAt, now), relativeTo: now)

        return LocalizedStringResource.agentLastActive(time: time).resolved(in: locale)
    }
}

extension Components.Schemas.MeAgent {
    fileprivate var rowID: String { "\(owner.map { String($0.id) } ?? "-")/\(name)" }
}
