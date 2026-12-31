import Foundation
import HTTPTypes
import os
import Testing

@testable import StrideKit

struct FixtureAPITests {
    @Test("the notification settings fixture reads as the client reads the operation")
    func notificationSettings() async throws {
        let read = try await FixtureAPI().client.getMyNotificationSettings().ok.body.json.data

        #expect(try FixtureAPI.notificationSettings() == read)
    }

    @Test("answers the operations that have no body")
    func noContent() async throws {
        let api = FixtureAPI().client

        _ = try await api.signOutCurrentDevice().noContent
        _ = try await api.revokeMyDevice(path: .init(id: 1)).noContent
        _ = try await api.replaceMyGoalFollowToken(
            path: .init(id: 1),
            body: .json(.init(activityToken: "example-token", environment: .sandbox))
        ).noContent
        _ = try await api.stopFollowingMyGoal(path: .init(id: 1)).noContent
    }

    @Test("answers the attachment download with a PNG's bytes")
    func attachmentDownload() async throws {
        let path = Operations.GetMyTaskAttachment.Input.Path(id: 4812, attachmentId: 731)
        let body = try await FixtureAPI().client.getMyTaskAttachment(path: path).ok.body.any
        let bytes = try await Data(collecting: body, upTo: 1024)

        #expect(bytes.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    }

    @Test("a download of any type gives the bytes that were sent, JSON included")
    func attachmentBytesUnchanged() async throws {
        let sent = Data(#"{"data": 1}"#.utf8) + Data([0x0D, 0x0A, 0x00, 0xFF])
        let api = FixtureAPI(answeringPath: { id, _ in
            id == Operations.GetMyTaskAttachment.id ? (status: 200, body: sent) : nil
        }).client
        let path = Operations.GetMyTaskAttachment.Input.Path(id: 4812, attachmentId: 731)
        let body = try await api.getMyTaskAttachment(path: path).ok.body.any

        #expect(try await Data(collecting: body, upTo: 1024) == sent)
    }

    @Test("the attachment download gives a replaced file, and one picked when it is sent first")
    func replacedAttachment() async throws {
        let id = Operations.GetMyTaskAttachment.id
        let path = Operations.GetMyTaskAttachment.Input.Path(id: 4812, attachmentId: 731)
        let replaced = FixtureAPI(replacing: [id: Data("replaced".utf8)]).client
        let picked = FixtureAPI(replacing: [id: Data("replaced".utf8)], answering: { $0 == id ? Data("picked".utf8) : nil }).client

        let first = try await replaced.getMyTaskAttachment(path: path).ok.body.any
        let second = try await picked.getMyTaskAttachment(path: path).ok.body.any

        #expect(try await Data(collecting: first, upTo: 1024) == Data("replaced".utf8))
        #expect(try await Data(collecting: second, upTo: 1024) == Data("picked".utf8))
    }

    @Test("a replaced body is served for its own operation only")
    func replacedBody() async throws {
        let data = Data(#"{"data": []}"#.utf8)
        let api = FixtureAPI(replacing: [Operations.ListMyBoards.id: data]).client

        #expect(try await api.listMyBoards().ok.body.json.data.isEmpty)
        #expect(try await api.listMyDecisions().ok.body.json.data.items.isEmpty == false)
    }

    @Test("an answer picked at send time wins over a replacement, and nil falls through")
    func answeredAtSendTime() async throws {
        let empty = Data(#"{"data": []}"#.utf8)
        let emptyNext = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(
            replacing: [Operations.ListMyBoards.id: Data("{}".utf8)],
            answering: { id in
                guard id == Operations.ListMyBoards.id || id == Operations.ListMyReviews.id else { return nil }
                return emptyNext.withLock { $0 } ? empty : nil
            }
        ).client

        #expect(try await api.listMyReviews().ok.body.json.data.isEmpty == false)
        emptyNext.withLock { $0 = true }
        #expect(try await api.listMyReviews().ok.body.json.data.isEmpty)
        #expect(try await api.listMyBoards().ok.body.json.data.isEmpty)
        #expect(try await api.listMyDecisions().ok.body.json.data.items.isEmpty == false)
    }

    @Test("a body that does not match the contract fails")
    func wrongBody() async {
        let api = FixtureAPI(replacing: [Operations.ListMyBoards.id: Data("{}".utf8)]).client

        await #expect(throws: (any Error).self) {
            _ = try await api.listMyBoards().ok.body.json
        }
    }

    @Test("an unreachable operation fails as if the device were offline, and only that one")
    func unreachable() async throws {
        let api = FixtureAPI(unreachable: [Operations.GetMe.id]).client

        await #expect(throws: (any Error).self) { _ = try await api.getMe() }
        do {
            _ = try await api.getMe()
        } catch {
            #expect(SignInError(classifying: error) == .network)
        }
        #expect(try await api.listMyBoards().ok.body.json.data.isEmpty == false)
    }

    @Test("a device that goes offline fails every request after it, as the network would")
    func goesOffline() async throws {
        let offline = OSAllocatedUnfairLock(initialState: false)
        let api = FixtureAPI(isOffline: { offline.withLock { $0 } }).client
        #expect(try await api.getMe().ok.body.json.data.user.displayName.isEmpty == false)

        offline.withLock { $0 = true }

        do {
            _ = try await api.listMyBoards()
            Issue.record("an offline request answered")
        } catch {
            #expect(SignInError(classifying: error) == .network)
        }
    }

    @Test("the locked plan answers me for a person without the Organization plan")
    func lockedPlan() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.lockedPlan).client
        let me = try await api.getMe().ok.body.json.data
        let fixture = try await FixtureAPI().client.getMe().ok.body.json.data

        #expect(me.appUnlocked == false)
        #expect(fixture.appUnlocked)
        #expect(me.user.id == fixture.user.id)
    }

    @Test("the large review answers a change no phone may approve")
    func largeReview() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.largeReview).client
        let review = try await api.getMyReview(path: .init(taskId: 4812)).ok.body.json.data
        let fixture = try await FixtureAPI().client.getMyReview(path: .init(taskId: 4812)).ok.body.json.data

        #expect(review.approvableHere == false)
        #expect(review.approvableHereReason?.value1 == .tooLargeForPhone)
        #expect(review.size.files == 14)
        #expect(review.size.changedLines == 652)
        #expect(review.size.largeChange)
        // The file list agrees with the size: 14 rows, 652 changed lines.
        #expect(review.files.count == 14)
        #expect(review.files.reduce(0) { $0 + ($1.additions ?? 0) + ($1.deletions ?? 0) } == 652)
        #expect(Set(review.files.map(\.path)).count == 14)
        #expect(fixture.approvableHere)
        #expect(review.task.id == fixture.task.id)
    }

    @Test("the archived task is archived and has older comments on the web")
    func archivedTask() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.archivedTask).client
        let task = try await api.getMyTask(path: .init(id: 4812)).ok.body.json.data
        let fixture = try await FixtureAPI().client.getMyTask(path: .init(id: 4812)).ok.body.json.data

        #expect(task.archivedAt == Date(timeIntervalSince1970: 1_795_334_400))
        #expect(task.hasMoreComments)
        #expect(fixture.archivedAt == nil)
        #expect(fixture.hasMoreComments == false)
        #expect(task.id == fixture.id)
        #expect(task.comments.count == fixture.comments.count)
    }

    @Test("the boards across workspaces decode, with one shared board and a captured card")
    func boardsAcrossWorkspaces() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.boardsAcrossWorkspaces).client
        let boards = try await api.listMyBoards().ok.body.json.data
        let page = try await api.getMyBoardColumn(path: .init(id: 13, name: "Backlog"), query: .init(page: 1))
            .ok.body.json.data

        #expect(boards.map(\.id) == [12, 13, 14, 20, 31])
        #expect(boards.map { $0.workspace?.name } == ["Engineering", "Engineering", "Go to market", "Personal", nil])
        #expect(boards.last?.group.value1 == .shared)
        #expect(boards.last?.access.value1 == .readOnly)
        #expect(page.tasks.map(\.identifier) == ["D431", "W2714", "W2715", "W2716", "W2720"])
        #expect(page.total == 5)
        #expect(page.nextPage == nil)
        let captured = try #require(page.tasks.last)
        #expect(captured.label == nil)
        #expect(captured.criteriaCount == 0)
        #expect(captured.keyFilesCount == 0)
        #expect(captured.securityConsiderationsCount == 0)
    }

    @Test("the empty board column has no tasks and no next page")
    func emptyBoardColumn() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.emptyBoardColumn).client
        let page = try await api.getMyBoardColumn(path: .init(id: 13, name: "Backlog"), query: .init(page: 1))
            .ok.body.json.data

        #expect(page.tasks.isEmpty)
        #expect(page.total == 0)
        #expect(page.nextPage == nil)
    }

    @Test(
        "each Goals filter's stub list decodes, newest first, with the same counts",
        arguments: [
            (Operations.ListMyGoals.Input.Query.FilterPayload.open, ["G93", "G91", "G88"]),
            (.done, ["G80"]),
            (.noTarget, ["G93"]),
        ]
    )
    func goalList(filter: Operations.ListMyGoals.Input.Query.FilterPayload, identifiers: [String]) async throws {
        let api = FixtureAPI(replacing: [Operations.ListMyGoals.id: try FixtureAPI.goalList(filter)]).client
        let list = try await api.listMyGoals(query: .init(filter: filter)).ok.body.json.data

        #expect(list.goals.map(\.identifier) == identifiers)
        #expect(list.filter.value1?.rawValue == filter.rawValue)
        #expect(list.filters == .init(open: 3, done: 1, noTarget: 1))
        #expect(list.total == identifiers.count)
        #expect(list.nextPage == nil)
    }

    @Test("an empty Goals filter has no goals and keeps the other filters' counts")
    func emptyGoalList() async throws {
        let api = FixtureAPI(replacing: [Operations.ListMyGoals.id: try FixtureAPI.goalList(.done, empty: true)]).client
        let list = try await api.listMyGoals(query: .init(filter: .done)).ok.body.json.data

        #expect(list.goals.isEmpty)
        #expect(list.total == 0)
        #expect(list.filters == .init(open: 3, done: 0, noTarget: 1))
    }

    @Test("the stub Goals list has a failed hook, a goal outside every target and two boards")
    func goalListShapes() async throws {
        let api = FixtureAPI(replacing: [Operations.ListMyGoals.id: try FixtureAPI.goalList(.open)]).client
        let goals = try await api.listMyGoals(query: .init(filter: .open)).ok.body.json.data.goals

        #expect(goals.map(\.hookFailed) == [false, true, false])
        #expect(goals.map { $0.target?.name } == [nil, "1.0 launch", "1.0 launch"])
        #expect(Set(goals.map(\.board.name)) == ["Mobile", "Platform"])
    }

    @Test("a path answer answers one board's column and leaves another's")
    func pathAnswer() async throws {
        let notFound = Data(#"{"error": "Not Found"}"#.utf8)
        let api = FixtureAPI(
            replacing: try FixtureAPI.boardsAcrossWorkspaces,
            answeringPath: { id, path in
                id == Operations.GetMyBoardColumn.id && path.contains("/boards/13/") ? (404, notFound) : nil
            }
        ).client

        let gone = try await api.getMyBoardColumn(path: .init(id: 13, name: "Backlog"), query: .init(page: 1))
        let shown = try await api.getMyBoardColumn(path: .init(id: 12, name: "Backlog"), query: .init(page: 1))

        guard case .notFound = gone else {
            Issue.record("board 13 did not answer 404: \(gone)")
            return
        }
        #expect(try shown.ok.body.json.data.total == 5)
    }

    @Test("the bare task has a long description and nothing else")
    func bareTask() async throws {
        let api = FixtureAPI(replacing: try FixtureAPI.bareTask).client
        let task = try await api.getMyTask(path: .init(id: 4812)).ok.body.json.data

        #expect(task.description == FixtureAPI.bareDescription)
        #expect(FixtureAPI.bareDescription.components(separatedBy: "\n\n").count == 3)
        #expect(FixtureAPI.bareDescription.count > 500)
        #expect(task.acceptanceCriteria == nil)
        #expect(task.keyFiles.map(\.filePath) == ["lib/kanban_web/live/org_live/members.ex"])
        #expect(task.keyFiles.first?.note == nil)
        #expect(task.securityConsiderations.isEmpty)
        #expect(task.comments.isEmpty)
        #expect(task.hasMoreComments == false)
        #expect(task.archivedAt == nil)
    }

    @Test("throws for an operation with no fixture")
    func missingFixture() {
        #expect(throws: (any Error).self) { try FixtureAPI.fixture(named: "noSuchOperation") }
    }

    @MainActor
    @Test("a view model loads from the fixtures through the protocol")
    func viewModel() async throws {
        let model = ExampleViewModel(api: FixtureAPI().client)

        try await model.load()

        #expect(model.titles.first == "Add a sign-in screen")
    }

    @Test("a status override answers with that status, and the send listener hears the body")
    func statusAndSend() async throws {
        let heard = OSAllocatedUnfairLock<[(String, Data?)]>(initialState: [])
        let refusal = Data(#"{"error": "not_movable", "message": "moved"}"#.utf8)
        let locked = Data(#"{"error": "plan_required", "feature": "mobile_app", "message": "locked"}"#.utf8)
        let api = FixtureAPI(
            replacing: [Operations.MoveMyTaskToBacklog.id: refusal, Operations.CommentOnMyTask.id: locked],
            statuses: [
                Operations.MoveMyTaskToBacklog.id: 422,
                Operations.CommentOnMyTask.id: 403,
                Operations.GetMyGoalAfterGoal.id: 404,
            ],
            onSend: { id, body in heard.withLock { $0.append((id, body)) } }
        ).client

        let moved = try await api.moveMyTaskToBacklog(path: .init(id: 1))
        #expect(try moved.unprocessableContent.body.json.message == "moved")

        let comment = try await api.commentOnMyTask(path: .init(id: 1), body: .json(.init(content: "返信")))
        guard case .forbidden = comment else {
            Issue.record("expected 403, got \(comment)")
            return
        }

        // A status whose schema needs a body, sent without one, cannot be decoded.
        await #expect(throws: (any Error).self) { try await api.getMyGoalAfterGoal(path: .init(id: 1)) }

        let sent = heard.withLock { $0 }
        #expect(sent.map(\.0) == [Operations.MoveMyTaskToBacklog.id, Operations.CommentOnMyTask.id, Operations.GetMyGoalAfterGoal.id])
        #expect(sent.last?.1 == nil)
        let body = try #require(sent.dropFirst().first?.1)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["content"] as? String == "返信")
    }

    @Test("the request listener hears each request's headers and body, even one that then fails offline")
    func requestHeaders() async throws {
        let heard = OSAllocatedUnfairLock<[(String, String?)]>(initialState: [])
        let bodies = OSAllocatedUnfairLock<[Data?]>(initialState: [])
        let key = HTTPField.Name("Idempotency-Key")!
        let api = FixtureAPI(
            unreachable: [Operations.ApproveMyReview.id],
            onRequest: { id, headers, body in
                heard.withLock { $0.append((id, headers[key])) }
                bodies.withLock { $0.append(body) }
            }
        ).client
        let body = Components.Schemas.ApproveReviewRequest(nonce: "N", signature: "S")

        await #expect(throws: (any Error).self) {
            try await api.approveMyReview(path: .init(taskId: 4812), headers: .init(idempotencyKey: "K-1"), body: .json(body))
        }
        _ = try await api.listMyReviews().ok

        let sent = heard.withLock { $0 }
        #expect(sent.map(\.0) == [Operations.ApproveMyReview.id, Operations.ListMyReviews.id])
        #expect(sent.map(\.1) == ["K-1", nil])
        let lost = try #require(bodies.withLock { $0.first } ?? nil)
        let json = try #require(try JSONSerialization.jsonObject(with: lost) as? [String: Any])
        #expect(json["nonce"] as? String == "N")
        #expect(bodies.withLock { $0.last } == .some(nil))
    }

    @Test(
        "a held request answers only after its hold returns, so another call finishes first",
        .timeLimit(.minutes(1))
    )
    func holdsARequest() async throws {
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let finished = OSAllocatedUnfairLock<[String]>(initialState: [])
        let api = FixtureAPI(hold: { id in
            guard id == Operations.ListMyReviews.id else { return }
            entered.continuation.yield()
            for await _ in release.stream { break }
        }).client

        let held = Task {
            _ = try await api.listMyReviews().ok
            finished.withLock { $0.append("reviews") }
        }
        // A fixture that never holds never says it entered, and the time
        // limit fails the test.
        for await _ in entered.stream { break }
        _ = try await api.listMyBoards().ok
        finished.withLock { $0.append("boards") }
        release.continuation.yield()
        try await held.value

        #expect(finished.withLock { $0 } == ["boards", "reviews"])
    }

    @Test("the example approval carries its challenge, and prints as redacted")
    func exampleApproval() async throws {
        let api = FixtureAPI().client
        let challenge = try await api.createMyReviewApprovalChallenge(
            path: .init(taskId: 4812),
            body: .json(.init(reviewFingerprint: String(repeating: "a", count: 64)))
        ).created.body.json.data

        let approval = try SignedApproval.example(for: challenge)

        #expect(approval.taskID == 4812)
        #expect(approval.nonce == challenge.nonce)
        #expect(approval.reviewRequestedAt == challenge.reviewRequestedAt)
        #expect(String(describing: approval) == "SignedApproval(redacted)")
    }
}
