import Foundation

/// What the Goals list holds for one filter: its rows so far, newest first
/// in the server's order, the next page to ask for, and when the first page
/// was fetched.
struct GoalsPage: Hashable, Sendable {
    var rows: [GoalsRow]
    var nextPage: Int?
    let fetchedAt: Date
}
