import SwiftUI

/// The iPad workspace's notices under the review's header: a conflict, the
/// large-change notice, a failed approval, and what a decision came to with
/// Next. The toasts are drawn in line, without the floating toast's shadow.
struct ReviewWorkspaceNotices: View {
    let conflict: ReviewConflictState?
    let largeChange: ReviewChangeSize?
    let approveProblem: LocalizedStringResource?
    let approvedMessage: LocalizedStringResource?
    let changesRequestedMessage: LocalizedStringResource?
    let reload: () -> Void
    let dismissProblem: () -> Void
    let next: () -> Void

    var body: some View {
        if let conflict {
            ReviewConflictNotice(conflict: conflict, reload: reload)
        }
        if let largeChange {
            ReviewLargeNotice(size: largeChange)
        }
        if let approveProblem {
            NoticeView(text: approveProblem, isProblem: true, identifier: "review-approve-problem", close: dismissProblem)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("review-problem-notice")
        }
        if let approvedMessage {
            DecisionToast(message: approvedMessage, kind: .approved, next: next, floats: false)
        }
        if let changesRequestedMessage {
            DecisionToast(message: changesRequestedMessage, kind: .changesRequested, next: next, floats: false)
        }
    }
}
