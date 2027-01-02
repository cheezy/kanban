import Foundation
import StrideKit

/// One agent of the Working now list: its avatar, its pill, what it works on
/// and when it was last active. The name and the task come from the server,
/// the task always from `current_tasks`, so a line `current_task` was worded
/// for version 1.0 with is never shown beside the light.
struct AgentRow: Identifiable, Hashable, Sendable {
    /// The owner and the name, since two people's agents can share a name.
    let id: String
    let avatar: AgentAvatarContent
    let chip: AgentChip
    /// Working, or waiting on a review: what counts as busy.
    let isBusy: Bool
    /// Its only open work waits in Review.
    let isWaiting: Bool
    let taskIdentifier: String?
    let taskTitle: String?
    /// It works on a task and its plugin reports nothing while it works, so
    /// the row says why it has no light.
    let saysNoLiveReporting: Bool
    let lastActiveAt: Date?

    /// `signal` is the agent's light now and `task` the task it comes from,
    /// both nil for an agent with none (`AgentRoster`).
    init(_ agent: Components.Schemas.MeAgent, signal: AgentSignal?, task: Components.Schemas.MeAgentHeldTask?) {
        let shown = task ?? agent.currentTasks.first(where: \.isInDoing)

        id = "\(agent.owner.map { String($0.id) } ?? "-")/\(agent.name)"
        avatar = AgentAvatarContent(name: agent.name)
        chip = AgentChip(agent, signal: signal)
        isWaiting = agent.status.value1 == .waiting
        isBusy = isWaiting || agent.status.value1 == .working
        taskIdentifier = shown?.identifier
        taskTitle = shown?.title
        saysNoLiveReporting = agent.liveReporting == false && agent.currentTasks.contains(where: \.isInDoing)
        lastActiveAt = agent.lastActiveAt
    }

    /// What it works on: the task its light comes from, else its task in
    /// Doing, or that it waits for a review.
    /// Nil for an idle agent, whose last activity says enough.
    func summary(in locale: Locale) -> String? {
        if let taskIdentifier, let taskTitle {
            return LocalizedStringResource.agentOnTask(identifier: taskIdentifier, title: taskTitle).resolved(in: locale)
        }
        guard isWaiting else { return nil }

        return LocalizedStringResource.agentWaitingReview.resolved(in: locale)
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
