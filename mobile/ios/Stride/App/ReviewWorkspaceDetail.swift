/// What the iPad review workspace's detail column shows: the review picked
/// in the queue, a prompt to pick one, or the empty queue's message.
enum ReviewWorkspaceDetail: Equatable, Sendable {
    case review(Int)
    case pick
    case empty
}
