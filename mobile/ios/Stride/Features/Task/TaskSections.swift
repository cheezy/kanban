import SwiftUI

/// The read-only task, in order: the header, the notice that its review was
/// already decided when a review push opened it, the archived notice when it
/// was archived, the description, the acceptance criteria, the key files, the
/// security considerations and the comments. The server's text is shown as
/// plain text.
struct TaskSections: View {
    let content: TaskDetailContent
    var saysDecided = false
    let canOpenOnWeb: Bool
    let openOnWeb: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TaskHeader(content: content)
            if saysDecided {
                TaskDecidedNotice()
            }
            if content.isArchived {
                TaskArchivedNotice()
            }
            CardSection(title: .taskDescription, identifier: "task-description") {
                if let description = content.description {
                    Text(verbatim: description)
                        .textStyle(.body)
                        .foregroundStyle(ColorToken.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("task-description-text")
                } else {
                    TaskEmptyLine(text: .taskNoDescription, identifier: "task-description-empty")
                }
            }
            CardSection(title: .taskCriteria, identifier: "task-criteria") {
                TaskTextList(lines: content.criteria, empty: .taskNoCriteria, identifier: "task-criteria")
            }
            CardSection(title: .taskKeyFiles, identifier: "task-key-files") {
                TaskKeyFilesList(files: content.keyFiles)
            }
            CardSection(title: .taskSecurity, identifier: "task-security") {
                TaskTextList(lines: content.securityNotes, empty: .taskNoSecurity, identifier: "task-security")
            }
            CardSection(title: .taskComments, identifier: "task-comments") {
                TaskCommentsList(
                    comments: content.comments,
                    hasMore: content.hasMoreComments,
                    canOpenOnWeb: canOpenOnWeb,
                    openOnWeb: openOnWeb
                )
            }
            .id(TaskScrollTarget.comments)
        }
    }
}
