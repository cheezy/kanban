import SwiftUI

/// "This task was archived.", above the task, in the design's `.notice`.
struct TaskArchivedNotice: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "archivebox")
                .foregroundStyle(ColorToken.stDoing.color)
                .accessibilityHidden(true)
            Text(.taskArchived)
                .textStyle(.subheadline)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(ColorToken.stDoingSoft.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("task-archived")
    }
}
