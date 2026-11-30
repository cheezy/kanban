import StrideKit

extension DecisionKind {
    /// The push a decision of this kind is sent as, whose keys a medium
    /// widget row carries so it opens what the push opens (design section
    /// 6.20). Ready is empty has no push, so its row opens Now.
    var pushKind: NotificationKind? {
        switch self {
        case .review: .reviewRequested
        case .released: .taskUnclaimed
        case .claimExpired: .claimExpired
        case .hookFailed: .afterGoalFailed
        case .readyEmpty: nil
        }
    }
}
