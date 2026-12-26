import Foundation
import StrideKit

/// The nine push switches, each on or off.
struct PushSwitchSet: Hashable, Sendable {
    private var on: Set<PushEvent>

    /// The switches with `on` turned on and the rest off.
    init(on: some Sequence<PushEvent>) {
        self.on = Set(on)
    }

    init(_ server: Components.Schemas.PushSwitches) {
        let values: [PushEvent: Bool] = [
            .reviewRequested: server.reviewRequested,
            .taskUnclaimed: server.taskUnclaimed,
            .claimExpired: server.claimExpired,
            .afterGoalFailed: server.afterGoalFailed,
            .taskReviewed: server.taskReviewed,
            .goalCompleted: server.goalCompleted,
            .targetStatusChanged: server.targetStatusChanged,
            .mentioned: server.mentioned,
            .agentWaiting: server.agentWaiting,
        ]
        self.init(on: values.filter(\.value).keys)
    }

    subscript(event: PushEvent) -> Bool {
        get { on.contains(event) }
        set {
            if newValue { on.insert(event) } else { on.remove(event) }
        }
    }

    /// Every switch, as the server names them, for a change that sets them all.
    var payload: Components.Schemas.NotificationSettingsUpdate.SwitchesPayload {
        let values = Dictionary(uniqueKeysWithValues: PushEvent.allCases.map { ($0.rawValue, self[$0]) })
        return .init(additionalProperties: values)
    }
}
