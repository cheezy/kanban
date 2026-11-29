import Foundation
import StrideKit

/// The two presets the prompt offers. Each only sets the person's switches
/// on the server, which applies the preset when the mode changes.
enum NotifyMode: CaseIterable, Sendable {
    /// Only what holds up an agent: reviews, released tasks, expired claims
    /// and failed goal hooks. The default.
    case decisions
    /// Also finished reviews and goals, target changes and mentions.
    case every

    /// The mode the server stored, where an unknown one reads as the default.
    init(stored: String) {
        self = stored == "every" ? .every : .decisions
    }

    var title: LocalizedStringResource {
        switch self {
        case .decisions: .notifyDecisions
        case .every: .notifyEvery
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .decisions: .notifyDecisionsDetail
        case .every: .notifyEveryDetail
        }
    }

    var payload: Components.Schemas.NotificationSettingsUpdate.ModePayload {
        switch self {
        case .decisions: .decisions
        case .every: .every
        }
    }
}
