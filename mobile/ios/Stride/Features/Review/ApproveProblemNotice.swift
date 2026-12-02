import SwiftUI

/// Why an approval did not go through, above the review's buttons on a phone
/// and under the workspace's header on an iPad, with the link to the plans
/// when the plan is what stopped it (W2969).
struct ApproveProblemNotice: View {
    let problem: ApproveProblem
    let close: () -> Void

    var body: some View {
        NoticeView(text: problem.text, isProblem: true, identifier: "review-approve-problem", close: close) {
            if problem.offersPlans {
                PlansLink(identifier: "review-plans")
            }
        }
        // The whole notice, Close and the link included, for the audit; the
        // toasts name themselves, and a container around one alone would
        // take its identifier.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-problem-notice")
    }
}

#if DEBUG
#Preview("Plan required") {
    ApproveProblemNotice(problem: .planRequired) {}
        .padding()
        .background(ColorToken.bg.color)
}

#Preview("German, largest text") {
    ApproveProblemNotice(problem: .planRequired) {}
        .padding()
        .background(ColorToken.bg.color)
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}
#endif
