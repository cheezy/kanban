import SwiftUI

/// The target's progress: the bar of its tasks, then how much work is done
/// and the estimated finish, in the at-risk colour when the estimate slipped
/// past the target date.
struct TargetProgressSection: View {
    @Environment(\.locale) private var locale

    let content: TargetDetailContent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The Work done row reads the same counts, so VoiceOver skips
            // the bar, which alone would be an 8-point element too small to
            // touch.
            ProgressBar(counts: content.header.progress)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                TargetValueRow(label: .targetWorkDone, value: content.workDone(in: locale), isWarning: false)
                    .accessibilityIdentifier("target-work-done")
                if let finish = content.estimatedFinish(in: locale) {
                    Divider().overlay(ColorToken.line.color)
                    TargetValueRow(label: .targetEstimatedFinish, value: finish, isWarning: content.estimateSlipped)
                        .accessibilityIdentifier("target-estimated-finish")
                }
            }
        }
        .cardChrome(.task)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("target-progress")
    }
}
