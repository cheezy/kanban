import SwiftUI

/// The identifier, priority and column, and the title.
struct TaskHeader: View {
    let content: TaskDetailContent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8) {
                IdentifierWithPriority(identifier: content.identifier, priority: content.priority)
                // The board's owner names the columns, so the name shows as
                // the server sent it.
                Text(verbatim: content.column)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink2.color)
                    .accessibilityIdentifier("task-column")
            }

            Text(verbatim: content.title)
                .textStyle(.title)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("task-name")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
