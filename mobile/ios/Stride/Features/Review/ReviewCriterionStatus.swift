/// The reviewer's status of one acceptance criterion. The server passes the
/// stored value through, usually `met` or `not_met`; anything else, or none,
/// is not assessed, so a status this build does not know never reads as met.
enum ReviewCriterionStatus: Hashable, Sendable {
    case met
    case notMet
    case notAssessed

    init(apiValue: String?) {
        switch apiValue {
        case "met": self = .met
        case "not_met": self = .notMet
        default: self = .notAssessed
        }
    }

    /// The verdict whose icon and ink the line shows: a check in green, a
    /// cross in red, or a dash in grey.
    var verdict: VerdictState {
        switch self {
        case .met: .passed
        case .notMet: .failed
        case .notAssessed: .notAssessed
        }
    }
}
