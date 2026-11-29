import Foundation
import StrideKit

/// The state an agent's pill says, from the roster's fields: Stuck whenever
/// the server says so, then Doing for a task in Doing, Review for one waiting
/// in Review, and Idle, or Dormant after 14 quiet days, otherwise. A status
/// this build does not know reads as Idle, so nothing claims work it cannot see.
enum AgentChip: Hashable, Sendable {
    case stuck
    case doing
    case review
    case idle
    case dormant

    init(_ agent: Components.Schemas.MeAgent) {
        self =
            switch (agent.stuck, agent.status.value1) {
            case (true, _): .stuck
            case (false, .working): .doing
            case (false, .waiting): .review
            case (false, .idle), (false, nil): agent.dormant ? .dormant : .idle
            }
    }

    var label: LocalizedStringResource {
        switch self {
        case .stuck: .agentStuck
        case .doing: .agentChipDoing
        case .review: .agentChipReview
        case .idle: .agentChipIdle
        case .dormant: .agentDormant
        }
    }

    var tone: StatusTone {
        switch self {
        case .stuck: .blocked
        case .doing: .doing
        case .review: .review
        case .idle, .dormant: .backlog
        }
    }
}
