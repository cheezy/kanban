import Foundation
import StrideKit

/// Sends one Request changes from the app (design section 6.7): the
/// reviewer's notes, with the `review_requested_at` the screen loaded, or the
/// review notification carried, and an idempotency key, a new one unless the
/// notes went out with one before. It asks for no Face ID, since a request for
/// changes approves nothing.
///
/// A request that never reached the server is sent once more with the same
/// key and the same body (decision 18), so a lost answer cannot send the notes
/// twice or turn into Already decided. The notes go only to the review
/// endpoint, and nothing here logs them.
@MainActor
struct RequestChangesFlow {
    let api: any StrideAPI
    /// The idempotency key for each new request.
    var newKey: @Sendable () -> String = { UUID().uuidString }

    /// Sends the sheet's notes for the review it shows, with `key` when they
    /// went out with it before.
    func send(_ notes: String, for content: ReviewContent, key: String? = nil) async -> RequestChangesAnswer {
        await send(notes, taskID: content.taskID, requestedAt: content.reviewRequestedAt, key: key ?? newKey())
            ?? .problem(.failed)
    }

    /// Sends the notes for the submission of `requestedAt`, which the sheet
    /// reads from the review and a reply from its notification. Nil when
    /// neither try was answered. The second try is not made once the task was
    /// cancelled, or when `mayResend` says no.
    func send(
        _ notes: String,
        taskID: Int,
        requestedAt: Date?,
        key: String,
        mayResend: @MainActor () -> Bool = { true }
    ) async -> RequestChangesAnswer? {
        let body = Components.Schemas.RequestReviewChangesRequest(reviewRequestedAt: requestedAt, notes: notes)
        if let answer = await Self.post(body, key: key, taskID: taskID, using: api) { return answer }
        guard Task.isCancelled == false, mayResend() else { return nil }

        return await Self.post(body, key: key, taskID: taskID, using: api)
    }

    /// The server's answer, or nil when the request did not reach it.
    private nonisolated static func post(
        _ body: Components.Schemas.RequestReviewChangesRequest,
        key: String,
        taskID: Int,
        using api: any StrideAPI
    ) async -> RequestChangesAnswer? {
        let output: Operations.RequestMyReviewChanges.Output
        do {
            output = try await api.requestMyReviewChanges(
                path: .init(taskId: taskID),
                headers: .init(idempotencyKey: key),
                body: .json(body)
            )
        } catch {
            if CallFailure.isTransport(error) { return nil }
            return .problem(CallFailure.isForbidden(error) ? .notAllowed : .failed)
        }

        switch output {
        case .ok:
            return .sent
        case .conflict(let response):
            return (try? response.body.json).map(RequestChangesAnswer.conflict) ?? .problem(.failed)
        case .notFound:
            return .gone
        // The client returns a 403 only when its body decodes as
        // `PlanRequired`, whose `error` is always plan_required; any other
        // 403 is thrown, and `CallFailure.isForbidden` reads it as Not
        // allowed (W2969).
        case .forbidden:
            return .problem(.planRequired)
        case .unprocessableContent:
            return .problem(.refused)
        default:
            return .problem(.failed)
        }
    }
}
