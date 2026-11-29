import SwiftUI

/// How long a goal's task has been in its column, short on screen and as
/// "In Doing for 2 hours" to VoiceOver, redrawn each minute.
struct GoalTaskAge: View {
    @Environment(\.locale) private var locale

    let row: GoalTaskRow

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(verbatim: row.age(at: context.date, in: locale))
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityLabel(Text(verbatim: row.ageReading(at: context.date, in: locale)))
                .accessibilityIdentifier("goal-task-age")
        }
    }
}
