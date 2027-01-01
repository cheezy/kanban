import os

@testable import Stride

/// The screen's notices about replies, as iOS would show them: one for each id,
/// the latest, until it is withdrawn. It remembers every one that was posted.
final class RecordingReplyNotices: Sendable {
    private struct Screen {
        var posted: [ReplyNotice] = []
        var shown: [String: ReplyNotice] = [:]
        var signOuts = 0
    }

    private let screen = OSAllocatedUnfairLock(initialState: Screen())

    /// Every notice posted, in order.
    var posted: [ReplyNotice] { screen.withLock { $0.posted } }

    /// The ids of the notices still on the screen.
    var shown: Set<String> { screen.withLock { Set($0.shown.keys) } }

    /// How often a sign-out asked for them all to go.
    var signOuts: Int { screen.withLock { $0.signOuts } }

    var notices: ReplyNotices {
        ReplyNotices(
            post: { notice in
                self.screen.withLock { screen in
                    screen.posted.append(notice)
                    screen.shown[notice.id] = notice
                }
            },
            withdraw: { taskID in
                self.screen.withLock { $0.shown[ReplyNotice.id(taskID: taskID)] = nil }
            },
            withdrawAll: {
                self.screen.withLock { screen in
                    screen.signOuts += 1
                    for id in ReplyNotices.withdrawnAtSignOut(Array(screen.shown.keys)) { screen.shown[id] = nil }
                }
            }
        )
    }
}
