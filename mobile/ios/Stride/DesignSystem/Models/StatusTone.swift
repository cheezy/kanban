/// A status colour pair: the soft fill of a pill and the ink of its text.
enum StatusTone: CaseIterable, Sendable {
    case backlog
    case ready
    case doing
    case review
    case done
    case blocked
    /// No status colour: grey, as an agent's Silent light.
    case muted

    var ink: ColorToken {
        switch self {
        case .backlog: .stBacklog
        case .ready: .stReady
        case .doing: .stDoing
        case .review: .stReview
        case .done: .stDone
        case .blocked: .stBlocked
        case .muted: .ink2
        }
    }

    var fill: ColorToken {
        switch self {
        case .backlog: .stBacklogSoft
        case .ready: .stReadySoft
        case .doing: .stDoingSoft
        case .review: .stReviewSoft
        case .done: .stDoneSoft
        case .blocked: .stBlockedSoft
        case .muted: .surface2
        }
    }
}
