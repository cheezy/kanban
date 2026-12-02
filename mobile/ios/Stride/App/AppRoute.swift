/// A screen pushed onto a tab's stack, by the identifier the server gives it.
/// A deep link or a notification names one, and the tab's stack shows it.
enum AppRoute: Hashable, Sendable {
    /// A read-only task, on its board, scrolled to its comments when asked.
    case task(TaskTarget)
    /// A task's review, by the task's numeric id, which the review API takes.
    case review(Int)
    /// One changed file of a task's review, with the review's file list so
    /// the file screen can page through the others.
    case reviewFile(ReviewFileTarget)
    /// A goal's status screen, by the goal's numeric id, which the goals API
    /// takes.
    case goal(Int)
    /// A target's screen, by the target's numeric id, which the targets API
    /// takes. Its owner and a read-only viewer open it.
    case target(Int)
    /// A board, opened on `column` when one is named.
    case board(String, column: BoardColumn? = nil)
}
