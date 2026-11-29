import SwiftUI

/// "Already decided", above a task a review push opened once its review was
/// no longer pending (design section 6.20), in the design's `.notice`.
struct TaskDecidedNotice: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark.seal")
                .foregroundStyle(ColorToken.stReview.color)
                .accessibilityHidden(true)
            Text(.reviewAlreadyDecided)
                .textStyle(.subheadline)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(ColorToken.stReviewSoft.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("task-decided")
    }
}
