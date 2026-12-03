import Foundation

/// A sheet a Now card's action opens over the screen.
enum NowSheet: Identifiable {
    case reply(ReplyModel)
    case attempt(HookAttemptModel)

    /// A reply on its way, whose Cancel is off so its answer is not lost.
    @MainActor
    var isSending: Bool {
        switch self {
        case .reply(let reply): reply.isSending
        case .attempt: false
        }
    }

    var id: String {
        switch self {
        case .reply(let reply): "reply-\(reply.cardID)"
        case .attempt(let attempt): "attempt-\(attempt.cardID)"
        }
    }
}
