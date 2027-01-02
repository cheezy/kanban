import Foundation
import StrideKit

/// What a chip under an agent's name says: the step a task is in and how
/// long it has been there, a hook that failed, or what a session between
/// tasks runs. It carries names only, never a command or its output.
enum AgentStepChip: Hashable, Sendable {
    /// A step with a word of its own. Its start is on the phone's clock, nil
    /// when the server sent none, and then no time shows.
    case step(AgentStep, since: Date?)
    /// A hook, or a step this build does not know, by the name it was sent.
    case named(String, since: Date?)
    case hookFailed(String)
    case waitingForReview
    /// In Doing with no step known: the task's column.
    case doing
    /// Its agent's plugin reports nothing while it works.
    case notReporting
    /// What a session between tasks runs, such as `after_review`.
    case running(String)

    /// A task's chips: its failed hook first, then where it is. A hook that
    /// failed is not running any more, so it is not named again as the step.
    /// A column this build does not know shows its name as sent.
    /// `isReporting` is false only for an agent the server says is not.
    static func chips(
        for task: Components.Schemas.MeAgentHeldTask,
        isReporting: Bool,
        clockOffset: TimeInterval
    ) -> [AgentStepChip] {
        let failed = task.failedHook.flatMap(\.nonEmpty)
        let step = task.step.flatMap(\.nonEmpty).flatMap { $0 == failed ? nil : $0 }
        let place: AgentStepChip? =
            if task.column.value1 == .review {
                .waitingForReview
            } else if !task.isInDoing {
                task.column.value2.map { .named($0, since: nil) }
            } else if !isReporting {
                .notReporting
            } else if let step {
                AgentStepChip(step: step, since: task.stepStartedAt?.addingTimeInterval(clockOffset))
            } else {
                failed == nil ? .doing : nil
            }

        return [failed.map(AgentStepChip.hookFailed), place].compactMap(\.self)
    }

    private init(step name: String, since start: Date?) {
        self = AgentStep(rawValue: name).map { .step($0, since: start) } ?? .named(name, since: start)
    }

    /// "Implementing · 8 min", counted to `now`, in hours and minutes from an
    /// hour on and in days from a day on.
    func text(in locale: Locale, now: Date) -> String {
        let name = name(in: locale)
        guard let start else { return name }

        let time = ElapsedTime.detailed(since: start, at: now, in: locale)
        return LocalizedStringResource.agentStepTime(step: name, time: time).resolved(in: locale)
    }

    /// The same for VoiceOver, with the time's units in full.
    func spoken(in locale: Locale, now: Date) -> String {
        let name = name(in: locale)
        guard let start else { return name }

        let time = ElapsedTime.detailed(since: start, at: now, in: locale, width: .wide)
        return LocalizedStringResource.agentSpokenStep(step: name, time: time).resolved(in: locale)
    }

    /// The tone it is filled with; nil for a chip that is a fact and not a
    /// state, which has no fill.
    var tone: StatusTone? {
        switch self {
        case .step, .named, .doing: .doing
        case .hookFailed: .blocked
        case .waitingForReview: .review
        case .notReporting, .running: nil
        }
    }

    var isOutlined: Bool { self == .notReporting }

    /// Holds a name from the server, in the face names of code are set in.
    var isCode: Bool {
        switch self {
        case .named, .hookFailed, .running: true
        case .step, .waitingForReview, .doing, .notReporting: false
        }
    }

    /// Whether a word too wide for its line may take a hyphen. Never in a
    /// name that stands alone: the hyphen would read as part of it.
    var hyphenates: Bool {
        if case .named = self { false } else { true }
    }

    private var start: Date? {
        switch self {
        case .step(_, let start), .named(_, let start): start
        case .hookFailed, .waitingForReview, .doing, .notReporting, .running: nil
        }
    }

    private func name(in locale: Locale) -> String {
        switch self {
        case .step(let step, _): step.label.resolved(in: locale)
        case .named(let name, _): name
        case .hookFailed(let hook): LocalizedStringResource.agentHookFailed(hook: hook).resolved(in: locale)
        case .waitingForReview: LocalizedStringResource.agentWaitingReview.resolved(in: locale)
        case .doing: LocalizedStringResource.agentChipDoing.resolved(in: locale)
        case .notReporting: LocalizedStringResource.agentNoLiveReporting.resolved(in: locale)
        case .running(let activity): LocalizedStringResource.agentRunning(activity: activity).resolved(in: locale)
        }
    }
}

extension String {
    /// Nil for an empty name, which says nothing.
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}
