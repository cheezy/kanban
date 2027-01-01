import Foundation
import StrideKit

/// Sends the note the person typed on a review notification (design section
/// 6.13), with the submission time its push carried. The app can be in the
/// background then, with no screen, so nothing here asks for one.
///
/// A note that does not arrive is kept (`KeptReviewNotes`), and a notice says
/// why and opens the app. Nothing here approves, and nothing sends a kept note
/// by itself: only the person does, in the Request changes sheet.
@MainActor
struct NotificationReply {
    /// The same call the sheet makes; nil where the app has no client.
    let flow: RequestChangesFlow?
    let keptNotes: KeptReviewNotes
    let notices: ReplyNotices
    /// The sign-in the device has now (`AuthStore.signInID`).
    let signInID: @MainActor () throws -> String?
    /// Drops the cached review once it no longer waits on the person.
    var forgetReview: @MainActor (_ taskID: Int) async -> Void = { _ in }
    var background: BackgroundTime = .system

    /// Returns once the note was sent, or its notice was handed to iOS.
    func send(_ reply: ReviewReply) async {
        let owner = owner(of: reply)
        guard owner != .someoneElse else { return await post(.signInChanged, for: reply) }

        let note = RequestChangesNote(reply.text)
        guard note.hasText else { return await post(.empty, for: reply) }

        let kept = KeptReviewNote(
            signIn: reply.review.signIn,
            taskID: reply.review.taskID,
            requestedAt: reply.review.requestedAt,
            text: note.text,
            key: flow?.newKey() ?? UUID().uuidString
        )
        // Before the send, since iOS can end the app at any moment of it.
        keptNotes.keep(kept)
        guard note.isTooLong == false else { return await postKept(.tooLong, for: reply) }
        guard owner == .thisSignIn else { return await postKept(.locked, for: reply) }
        guard let flow else { return await postKept(.failed, for: reply) }

        await background.run {
            let answer = await flow.send(
                kept.text,
                taskID: kept.taskID,
                requestedAt: kept.requestedAt,
                key: kept.key,
                mayResend: { self.owner(of: reply) == .thisSignIn }
            )
            return Ending(answer)
        } then: { ending in
            await finish(reply, kept: kept, ending: ending ?? .notSent(.failed))
        }
    }

    /// Settles the kept note and says what the person should know.
    ///
    /// A note that is no longer the one kept for its task says nothing: a newer
    /// reply took its place, whose own notice speaks for both, or the Request
    /// changes sheet took it, where the person sends it, or discards it with
    /// Cancel as anything else typed there.
    private func finish(_ reply: ReviewReply, kept: KeptReviewNote, ending: Ending) async {
        switch ending {
        case .sent:
            // The notice first: another reply could post its own while the
            // cache forgets.
            if keptNotes.settle(kept) { notices.withdraw(kept.taskID) }
            await forgetReview(kept.taskID)
        case .over(let outcome):
            if keptNotes.settle(kept) { await post(outcome, for: reply) }
            if outcome != .conflict(.resubmitted) { await forgetReview(kept.taskID) }
        case .notSent where owner(of: reply) == .someoneElse:
            // A refused refresh ends the sign-in while the note is on its way.
            keptNotes.remove(key: kept.key)
            await post(.signInChanged, for: reply)
        case .notSent(let outcome):
            if keptNotes.holds(key: kept.key) { await postKept(outcome, for: reply) }
        }
    }

    /// Posts the notice about a note that is kept, and takes it away again when
    /// the sheet took the note before iOS had the notice.
    private func postKept(_ outcome: ReplyOutcome, for reply: ReviewReply) async {
        await post(outcome, for: reply)
        if keptNotes.holds(taskID: reply.review.taskID) == false { notices.withdraw(reply.review.taskID) }
    }

    /// Posts a notice, and takes the task's away again when the sign-in ended
    /// before iOS had it. The notice that says so has an id of its own and stays.
    private func post(_ outcome: ReplyOutcome, for reply: ReviewReply) async {
        await notices.post(ReplyNotice(outcome, for: reply))
        if owner(of: reply) == .someoneElse { notices.withdraw(reply.review.taskID) }
    }

    /// Whose the reply is: of the sign-in the push was delivered under.
    private func owner(of reply: ReviewReply) -> Owner {
        do {
            return try signInID() == reply.review.signIn ? .thisSignIn : .someoneElse
        } catch {
            return .unknown
        }
    }

    private enum Owner {
        case thisSignIn
        /// Nobody is signed in, or another sign-in took over.
        case someoneElse
        /// The Keychain refused the read, as before the first unlock.
        case unknown
    }

    /// What the server's answer means for the note.
    private enum Ending: Sendable {
        case sent
        /// The submission is over, so the note has nowhere to go.
        case over(ReplyOutcome)
        /// The note can be sent again.
        case notSent(ReplyOutcome)

        init(_ answer: RequestChangesAnswer?) {
            switch answer {
            case .sent?: self = .sent
            case .conflict(let conflict)?: self = .over(.conflict(ReviewConflictState(conflict)))
            case .gone?: self = .over(.gone)
            case .problem(let problem)?: self = .notSent(.problem(problem))
            case nil: self = .notSent(.offline)
            }
        }
    }
}
