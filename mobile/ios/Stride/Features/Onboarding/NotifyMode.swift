import Foundation
import StrideKit

/// The two presets the prompt and Settings offer. Each only sets the
/// person's switches on the server.
///
/// The server does not do all of that by itself. When the mode changes it
/// sets nine of the switches from its preset and leaves `agent_hook_failed`
/// and `agent_silent` as they were, since 1.0 of the app does not know them;
/// when the mode stays the same it sets none. So a save of a chosen mode
/// always names every switch of the `preset`, which the server then takes as
/// sent, and both modes mean the same here as on the web's settings page.
enum NotifyMode: CaseIterable, Sendable {
    /// Only what holds up an agent: reviews, released tasks, expired claims
    /// and failed goal hooks. The default.
    case decisions
    /// Also finished reviews and goals, target changes, mentions, and
    /// followed agents that wait, fail a hook or go silent.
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
    /// Every event the seven updates too, the two the server leaves alone
    /// among them.
    var preset: PushSwitchSet {
        switch self {
        case .decisions: PushSwitchSet(on: PushEvent.decisions)
        case .every: PushSwitchSet(on: PushEvent.decisions + PushEvent.updates)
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
