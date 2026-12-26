import Foundation
import StrideKit

/// The two presets the prompt offers. Each only sets the person's switches
/// on the server, which applies the preset when the mode changes.
enum NotifyMode: CaseIterable, Sendable {
    /// Only what holds up an agent: reviews, released tasks, expired claims
    /// and failed goal hooks. The default.
    case decisions
    /// Also finished reviews and goals, target changes, mentions and waiting
    /// agents.
    case every

    /// The mode the server stored, where an unknown one reads as the default.
    init(stored: String) {
        self = stored == "every" ? .every : .decisions
    }

    /// The mode whose preset `switches` are, or nil when they follow neither.
    init?(matching switches: PushSwitchSet) {
        guard let mode = Self.allCases.first(where: { $0.preset == switches }) else { return nil }

        self = mode
    }

    /// The switches the mode sets (design 7.9): the four decisions, and for
    /// Every event the five updates too.
    var preset: PushSwitchSet {
        switch self {
        case .decisions: PushSwitchSet(on: PushEvent.decisions)
        case .every: PushSwitchSet(on: PushEvent.allCases)
        }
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
