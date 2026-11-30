import Foundation

/// The read-only task a route opens: the task, its board, which the web page
/// for a task the app cannot show needs, whether it opens scrolled to its
/// comments, as a mention does, and whether it says its review was already
/// decided, as a review push does once it is no longer pending (design
/// section 6.20). It names the sheet it opens over the iPad's status
/// columns, so it is its own identity.
struct TaskTarget: Hashable, Identifiable, Sendable {
    let taskID: Int
    let boardID: Int
    var opensAtComments = false
    var alreadyDecided = false

    var id: Self { self }
}
