#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubPlanRequired` answers every approval challenge, approval and
/// request for changes with the server's 403 `plan_required`, as when the
/// person's plan lapses while a review is open, so a UI test sees the
/// locked plan notice and its link to the plans (W2969). Followed by
/// `forbidden`, it answers them with a 403 that is not `plan_required`, as
/// when the person's access to the board goes, whose body is not the
/// documented one, so the client throws it; followed by `gone`, with a 404,
/// as when the review left the person's queue.
nonisolated enum StubPlanRequired: String, CaseIterable {
    case planRequired
    case forbidden
    case gone

    static let argument = "-StrideStubPlanRequired"

    /// The stub `arguments` start: `forbidden` or `gone` when one follows
    /// the argument, `planRequired` for the argument alone or before any
    /// other; nil without the argument.
    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument) else { return nil }
        let next = arguments.dropFirst(index + 1).first
        self = next.flatMap(Self.init(rawValue:)) ?? .planRequired
    }

    /// The status and body each decision gets.
    var answer: (status: Int, body: Data) {
        switch self {
        case .planRequired:
            (403, Data(#"{"error": "plan_required", "feature": "mobile_app", "message": "The Stride app is available to boards in an Organization."}"#.utf8))
        case .forbidden:
            (403, Data(#"{"error": "Forbidden"}"#.utf8))
        case .gone:
            (404, Data(#"{"error": "Not Found"}"#.utf8))
        }
    }

    /// The answer a request gets in place of the fixtures', for `arguments`:
    /// the stub's answer to each decision; otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard let stub = Self(arguments: arguments) else { return { _, _ in nil } }

        let answer = stub.answer
        let decisions: Set<String> = [
            Operations.CreateMyReviewApprovalChallenge.id,
            Operations.ApproveMyReview.id,
            Operations.RequestMyReviewChanges.id,
        ]
        return { id, _ in decisions.contains(id) ? answer : nil }
    }
}
#endif
