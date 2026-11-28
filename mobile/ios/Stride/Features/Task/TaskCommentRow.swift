import Foundation

/// One comment on the task, its text kept as the server sent it, to be shown
/// as plain text.
struct TaskCommentRow: Hashable, Sendable, Identifiable {
    let id: Int
    /// The agent that wrote it, else the person's name ("Unknown" from the
    /// server when it has no author).
    let author: String
    let content: String
    let postedAt: Date

    /// When it was written, as the locale writes a date and time, in the
    /// person's time zone.
    func postedText(in locale: Locale, timeZone: TimeZone) -> String {
        postedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
    }
}
