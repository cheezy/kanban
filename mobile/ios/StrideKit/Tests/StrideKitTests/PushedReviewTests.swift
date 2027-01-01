import Foundation
import Testing

@testable import StrideKit

/// What a review push must carry before its notification takes a reply (W3455).
@Suite(.timeLimit(.minutes(1)))
struct PushedReviewTests {
    private static func push(_ changes: [String: String?] = [:]) -> [AnyHashable: Any] {
        var push: [String: String] = [
            "kind": "review_requested",
            "task_id": "4812",
            "board_id": "55",
            "review_requested_at": "2026-11-18T09:30:00Z",
            "stride_sign_in": "sign-in-1",
        ]
        for (key, value) in changes { push[key] = value }
        return push
    }

    @Test("a review push is read whole")
    func read() throws {
        let review = try #require(PushedReview(userInfo: Self.push()))

        #expect(review.taskID == 4812)
        #expect(review.boardID == 55)
        #expect(review.signIn == "sign-in-1")
        #expect(try StrideDateTranscoder().encode(review.requestedAt) == "2026-11-18T09:30:00Z")
    }

    @Test("the time goes back to the server as the same second it was pushed with", arguments: [
        ("2026-11-18T09:30:00Z", "2026-11-18T09:30:00Z"),
        ("2026-11-18T09:30:00.000Z", "2026-11-18T09:30:00Z"),
        ("2026-11-18T09:30:00.999Z", "2026-11-18T09:30:00Z"),
        ("2026-12-31T23:59:59.999999Z", "2026-12-31T23:59:59Z"),
        ("2026-11-18T10:30:07+01:00", "2026-11-18T09:30:07Z"),
    ])
    func wholeSeconds(pushed: String, sent: String) throws {
        let review = try #require(PushedReview(userInfo: Self.push(["review_requested_at": pushed])))

        #expect(try StrideDateTranscoder().encode(review.requestedAt) == sent)
    }

    @Test("a push whose time is missing or unreadable takes no reply", arguments: [
        nil, "", "yesterday", "2026-11-18", "1795000000", "2026-11-18 09:30:00", "2026-13-18T09:30:00Z",
    ])
    func unreadableTime(time: String?) {
        #expect(PushedReview(userInfo: Self.push(["review_requested_at": time])) == nil)
    }

    @Test("a push without a readable task or board takes no reply", arguments: ["task_id", "board_id"], [
        nil, "", "0", "-4812", "+4812", "x4812", "48.12", "٤٨", "99999999999999999999",
    ])
    func unreadableIDs(key: String, value: String?) {
        #expect(PushedReview(userInfo: Self.push([key: value])) == nil)
    }

    @Test("a push delivered under no sign-in takes no reply", arguments: [nil, ""])
    func noSignIn(signIn: String?) {
        #expect(PushedReview(userInfo: Self.push(["stride_sign_in": signIn])) == nil)
    }

    @Test("no other kind takes a reply, whatever it carries", arguments: NotificationKind.allCases.filter { $0 != .reviewRequested })
    func otherKinds(kind: NotificationKind) {
        #expect(PushedReview(userInfo: Self.push(["kind": kind.rawValue])) == nil)
    }

    @Test("a push with no kind, or one this version does not know, takes no reply", arguments: [nil, "", "Review_Requested"])
    func unknownKind(kind: String?) {
        #expect(PushedReview(userInfo: Self.push(["kind": kind])) == nil)
    }

    @Test("an id or a time that is not text takes no reply")
    func notText() {
        var push = Self.push()
        push["task_id"] = 4812
        #expect(PushedReview(userInfo: push) == nil)

        push = Self.push()
        push["review_requested_at"] = 1_795_000_000
        #expect(PushedReview(userInfo: push) == nil)
    }

    @Test("an id is digits alone, above zero", arguments: [("7", 7), ("0", nil), ("+7", nil), ("7a", nil), (" 7", nil), ("", nil)] as [(String, Int?)])
    func pushedID(text: String, id: Int?) {
        #expect(PushedID.read(text) == id)
    }
}
