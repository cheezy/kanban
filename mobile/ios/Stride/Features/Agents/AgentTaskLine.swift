import Foundation
import StrideKit

/// One task an agent holds, on its row: the identifier, the title, the chips
/// that say where it is, and the task it opens.
struct AgentTaskLine: Hashable, Sendable {
    let identifier: String
    let title: String
    let chips: [AgentStepChip]
    /// Nil when the server sent no ids, as an older one and a roster saved
    /// before they were added do. The line then opens nothing.
    let route: AppRoute?

    /// `clockOffset` is how far the phone's clock is ahead of the server's.
    init(_ task: Components.Schemas.MeAgentHeldTask, isReporting: Bool, clockOffset: TimeInterval) {
        identifier = task.identifier
        title = task.title
        chips = AgentStepChip.chips(for: task, isReporting: isReporting, clockOffset: clockOffset)
        route =
            if let id = task.id, let boardID = task.boardId {
                .task(TaskTarget(taskID: id, boardID: boardID))
            } else {
                nil
            }
    }

    /// "W2711 Add the member table, Implementing, 8 minutes".
    func spoken(in locale: Locale, now: Date) -> String {
        let step = chips
            .map { $0.spoken(in: locale, now: now) }
            .formatted(.list(type: .and, width: .narrow).locale(locale))

        return LocalizedStringResource.agentSpokenTask(identifier: identifier, title: title, step: step)
            .resolved(in: locale)
    }
}
