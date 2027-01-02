import Foundation
import StrideKit

/// The state an agent's pill says: its signal light where its tasks send one,
/// and the pill of version 1.0 where none does, from the roster's fields. That
/// one is Stuck whenever the server says so, then Doing for a task in Doing,
/// Review for one waiting in Review, and Idle, or Dormant after 14 quiet days,
/// otherwise. A status this build does not know reads as Idle, so nothing
/// claims work it cannot see. An agent with one task that went silent without
/// live reporting and one that reports is Stuck, unless its light is worse.
/// A session that holds no task has a row of its own, which says Between tasks.
enum AgentChip: Hashable, Sendable {
    case signal(AgentSignal)
    case stuck
    case doing
    case review
    case idle
    case dormant
    case between

    init(_ agent: Components.Schemas.MeAgent, signal: AgentSignal?) {
        self =
            switch (signal, agent.stuck, agent.status.value1) {
            case (let signal?, false, _): .signal(signal)
            case (let signal?, true, _) where signal >= .silent: .signal(signal)
            case (_, true, _): .stuck
            case (nil, false, .working): .doing
            case (nil, false, .waiting): .review
            case (nil, false, .idle), (nil, false, nil): agent.dormant ? .dormant : .idle
            }
    }

    var label: LocalizedStringResource {
        switch self {
        case .signal(let signal): signal.label
        case .stuck: .agentStuck
        case .doing: .agentChipDoing
        case .review: .agentChipReview
        case .idle: .agentChipIdle
        case .dormant: .agentDormant
        case .between: .agentChipBetween
        }
    }

    var tone: StatusTone {
        switch self {
        case .signal(let signal): signal.tone
        case .stuck: .blocked
        case .doing, .between: .doing
        case .review: .review
        case .idle, .dormant: .backlog
        }
    }

    /// The light's shape, so its colour is never the only sign. A 1.0 pill
    /// has none.
    var shape: SignalShape? {
        switch self {
        case .signal(let signal): signal.shape
        case .between: .disc
        case .stuck, .doing, .review, .idle, .dormant: nil
        }
    }
}
