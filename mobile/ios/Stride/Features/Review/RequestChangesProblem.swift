import Foundation

/// Why a request for changes did not go through, which the sheet says above
/// its field. The notes stay, so the person can send them again.
enum RequestChangesProblem: Hashable, Sendable {
    /// The person's access changed: a 403 other than `plan_required`.
    case notAllowed
    /// 403 `plan_required`: the person's plan, or the task's board, does not
    /// include the app. Sending again waits on a plan change.
    case planRequired
    /// 422: Stride refused the notes, as blank or holding a character it
    /// cannot keep.
    case refused
    case failed

    var text: LocalizedStringResource {
        switch self {
        case .notAllowed: .nowNotAllowed
        case .planRequired: .signInLockedTitle
        case .refused: .reviewChangesRefused
        case .failed: .nowActionFailed
        }
    }

    /// Whether the sheet links to the plans, as the locked panel does: only
    /// when the plan is what stopped the notes.
    var offersPlans: Bool { self == .planRequired }
}
