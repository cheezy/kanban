/// How a reply to a review notification ended, when its note did not reach the
/// agent. A note that did says nothing.
enum ReplyOutcome: Hashable, Sendable {
    /// Neither try was answered.
    case offline
    /// The app ran out of time, or has no client to send it with.
    case failed
    /// The device was not unlocked since it restarted, so nobody is known to be
    /// signed in yet.
    case locked
    case empty
    case tooLong
    /// Nobody is signed in any more, or it is another sign-in than the one the
    /// notification came to.
    case signInChanged
    case conflict(ReviewConflictState)
    /// The task is gone, or no longer on one of the person's boards.
    case gone
    /// The server refused it.
    case problem(RequestChangesProblem)
}
