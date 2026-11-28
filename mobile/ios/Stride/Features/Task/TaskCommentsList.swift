import SwiftUI

/// The last 20 comments, oldest first, each with its author and when it was
/// written; and, when there are older ones, a button to the web, which has
/// them.
struct TaskCommentsList: View {
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let comments: [TaskCommentRow]
    let hasMore: Bool
    let canOpenOnWeb: Bool
    let openOnWeb: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if hasMore {
                Button(action: openOnWeb) {
                    Label { Text(.taskOlderComments) } icon: { Image(systemName: "arrow.up.right.square") }
                }
                .buttonStyle(.stride)
                .disabled(!canOpenOnWeb)
                .accessibilityIdentifier("task-older-comments")
            }
            if comments.isEmpty {
                TaskEmptyLine(text: .taskNoComments, identifier: "task-comments-empty")
            }
            ForEach(comments) { comment in
                VStack(alignment: .leading, spacing: 4) {
                    authorLine {
                        Text(verbatim: comment.author)
                            .textStyle(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(ColorToken.ink.color)
                        Text(verbatim: comment.postedText(in: locale, timeZone: timeZone))
                            .textStyle(.footnote)
                            .foregroundStyle(ColorToken.ink2.color)
                    }
                    Text(verbatim: comment.content)
                        .textStyle(.body)
                        .foregroundStyle(ColorToken.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("task-comment")
            }
        }
    }

    /// The author and the time on one baseline, stacked at the accessibility
    /// text sizes, where a long name leaves the time no room.
    private var authorLine: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }
}
