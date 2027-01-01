import Foundation
import os
import Testing

@testable import Stride
@testable import StrideKit

/// What the review screen shows of one review: its sections in the design's
/// order, its files flagged first, what it shows offline, and the 409 states.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReviewModelTests {
    private nonisolated static let fetched = Date(timeIntervalSince1970: 1_795_000_000)

    private static func model(_ data: Data? = nil, statuses: [String: Int] = [:]) -> ReviewModel {
        let replacements = data.map { [Operations.GetMyReview.id: $0] } ?? [:]
        return ReviewModel(taskID: 4812, api: FixtureAPI(replacing: replacements, statuses: statuses).client)
    }

    private static func loaded(
        _ data: Data? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> ReviewContent {
        let model = model(data)
        await model.load()
        try #require(model.state == .review, sourceLocation: sourceLocation)
        return try #require(model.content, sourceLocation: sourceLocation)
    }

    /// Applies `change` to element `index` of the review's `key` array, and
    /// stops the test when the fixture has no such element.
    private static func edit(
        _ key: String,
        at index: Int,
        of review: inout [String: Any],
        sourceLocation: SourceLocation = #_sourceLocation,
        _ change: (inout [String: Any]) -> Void
    ) throws {
        var list = try #require(review[key] as? [[String: Any]], "no \(key)", sourceLocation: sourceLocation)
        try #require(list.indices.contains(index), "no \(key)[\(index)]", sourceLocation: sourceLocation)
        change(&list[index])
        review[key] = list
    }

    @Test("shows the header, the summary and the sections from the server")
    func header() async throws {
        let content = try await Self.loaded()

        #expect(content.identifier == "W101")
        #expect(content.title == "Add a sign-in screen")
        #expect(content.priority == .high)
        #expect(content.holdsUp == ["W102", "W103"])
        #expect(content.agent?.name == "Claude")
        #expect(content.timeSpent == .seconds(95 * 60))
        #expect(content.goal == "G11 Ship the first app build")
        #expect(content.summary == "Adds the sign-in screen and its view model, with tests for both themes.")
        #expect(content.pitfalls == Verdict(section: .pitfalls, state: .passed))
        #expect(content.checks == .allPassed)
        #expect(content.securityFindings == ReviewSeverityCounts(critical: 0, important: 0, minor: 1))
        #expect(content.holdsUpLabel(in: Self.en).map(Self.english) == "holds up W102, W103")
        let details = try #require(content.details(in: Self.en))
        #expect(details.hasPrefix("Claude · "))
        #expect(details.contains("35"))
        #expect(details.hasSuffix(" · G11 Ship the first app build"))
        #expect(content.approvableHere)
        #expect(content.size == ReviewChangeSize(files: 3, changedLines: 188))
    }

    @Test("shows 3 of 4 passed with the failed note")
    func threeOfFourPassed() async throws {
        let data = try DecisionFixtures.reviewData { review in
            try Self.edit("verdicts", at: 4, of: &review) { $0["status"] = "passed" }
        }
        let content = try await Self.loaded(data)

        #expect(content.tiles.map(\.verdict.section) == [.acceptanceCriteria, .testingStrategy, .patterns, .securityConsiderations])
        #expect(content.passed == 3)
        #expect(content.tiles.count == 4)
        let failed = try #require(content.tiles.first { $0.verdict.state == .failed })
        #expect(failed.verdict.section == .patterns)
        #expect(failed.note == "One view model reads the store directly.")
        #expect(content.tiles.filter { $0.verdict.state != .failed }.allSatisfy { $0.note == nil })
        let english = Self.english(.reviewPassed(passed: String(content.passed), count: content.tiles.count))
        #expect(english == "3 of 4 passed")
        // The verdicts come before the files, as the design orders them.
        let verdicts = try #require(content.sections.firstIndex(of: .verdicts))
        let files = try #require(content.sections.firstIndex(of: .files))
        #expect(verdicts < files)
    }

    @Test("a section not assessed is a tile that did not pass, and a passed note is not shown")
    func notAssessed() async throws {
        let data = try DecisionFixtures.reviewData { review in
            try Self.edit("verdicts", at: 0, of: &review) { $0["note"] = "Every criterion has a test." }
        }
        let content = try await Self.loaded(data)

        #expect(content.passed == 2)
        #expect(content.tiles.last?.verdict.state == .notAssessed)
        #expect(content.tiles.first?.note == nil)
    }

    @Test("the tiles go two to a row, and the failed notes follow in the tiles' order")
    func tileRowsAndNotes() async throws {
        let content = try await Self.loaded()

        #expect(content.tileRows.map { $0.map(\.verdict.section) } == [
            [.acceptanceCriteria, .testingStrategy], [.patterns, .securityConsiderations],
        ])
        #expect(content.failedNotes == ["One view model reads the store directly."])

        // Three tiles leave the last one a row of its own.
        let three = try await Self.loaded(try DecisionFixtures.reviewData { review in
            let verdicts = try #require(review["verdicts"] as? [[String: Any]])
            review["verdicts"] = verdicts.filter { $0["section"] as? String != "security_considerations" }
        })
        #expect(three.tileRows.map { $0.map(\.verdict.section) } == [[.acceptanceCriteria, .testingStrategy], [.patterns]])
    }

    @Test("a review with no verdicts shows no tiles")
    func noVerdicts() async throws {
        let content = try await Self.loaded(try DecisionFixtures.reviewData { $0["verdicts"] = [] })

        #expect(content.tiles.isEmpty)
        #expect(content.pitfalls == nil)
        #expect(content.tileRows.isEmpty)
        #expect(content.failedNotes.isEmpty)
    }

    @Test("a failed note in German is kept as the server sent it")
    func germanNote() async throws {
        let note = "Ein View-Model liest den Speicher direkt – Größe prüfen."
        let data = try DecisionFixtures.reviewData { review in
            try Self.edit("verdicts", at: 2, of: &review) { $0["note"] = note }
        }
        let content = try await Self.loaded(data)

        let third = try #require(content.tiles.dropFirst(2).first)
        #expect(third.note == note)
    }

    @Test("verdicts show before the checks and the files, and an empty section is left out")
    func sectionOrder() async throws {
        let content = try await Self.loaded()
        #expect(content.sections == [.summary, .verdicts, .checks, .files])

        let bare = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["summary"] = NSNull()
            review["verdicts"] = []
            review["files"] = []
        })
        #expect(bare.sections == [.checks])
    }

    @Test("the acceptance tile counts the criteria met, and only the acceptance tile")
    func acceptanceCount() async throws {
        let content = try await Self.loaded()
        let acceptance = try #require(content.tiles.first)
        #expect(acceptance.verdict.section == .acceptanceCriteria)
        #expect(acceptance.criteria == ReviewCriteriaCount(met: 2, count: 2))
        #expect(Self.english(try #require(acceptance.criteria).text) == "2/2")
        #expect(acceptance.reading(in: Self.en) == "Acceptance passed, 2 of 2 criteria met")
        #expect(content.tiles.dropFirst().allSatisfy { $0.criteria == nil })

        let oneMet = try await Self.loaded(try DecisionFixtures.reviewData { review in
            try Self.edit("acceptance_criteria", at: 1, of: &review) { $0["status"] = "not_met" }
        })
        #expect(oneMet.tiles.first?.criteria == ReviewCriteriaCount(met: 1, count: 2))

        let unrated = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["acceptance_criteria"] = [["criterion": "Signs in", "status": NSNull(), "evidence": NSNull()]]
        })
        #expect(unrated.tiles.first?.criteria == nil)
    }

    @Test("the project checks row says all passed, how many were not met, or not reported")
    func checksResults() async throws {
        let passed = try await Self.loaded()
        #expect(passed.checksResult(in: Self.en) == ReviewResult(text: "All passed", tone: .stDone))

        let notMet = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["project_checks"] = ["met": 3, "not_met": 2, "not_applicable": 0]
        })
        #expect(notMet.checksResult(in: Self.en) == ReviewResult(text: "2 not met", tone: .stBlocked))

        // A single check not met is not all passed, however many were met.
        let oneNotMet = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["project_checks"] = ["met": 5, "not_met": 1, "not_applicable": 0]
        })
        #expect(oneNotMet.checksResult(in: Self.en) == ReviewResult(text: "1 not met", tone: .stBlocked))

        let none = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["project_checks"] = ["met": 0, "not_met": 0, "not_applicable": 4]
        })
        #expect(none.checksResult(in: Self.en).tone == .ink2)
        #expect(none.checksResult(in: Self.en).text == Self.english(.nowAttemptNotReported))
    }

    @Test("the pitfalls pill says the verdict, not the section's name again", arguments: [
        ("passed", "Passed"),
        ("failed", "Failed"),
        ("not_assessed", "Not assessed"),
    ])
    func pitfallsText(status: String, word: String) async throws {
        let content = try await Self.loaded(try DecisionFixtures.reviewData { review in
            try Self.edit("verdicts", at: 3, of: &review) { $0["status"] = status }
        })

        #expect(content.pitfalls?.section == .pitfalls)
        #expect(content.pitfallsText(in: Self.en) == word)
    }

    @Test("a review with no verdicts shows no pitfalls pill")
    func noPitfallsText() async throws {
        let none = try await Self.loaded(try DecisionFixtures.reviewData { $0["verdicts"] = [] })

        #expect(none.pitfallsText(in: Self.en) == nil)
    }

    // An important finding with no critical one is still red. A nil count
    // leaves the fixture's one minor finding.
    @Test("the security row counts each severity and is red only for critical or important", arguments: [
        (nil, "1 minor", ColorToken.stDoing),
        (["critical": 1, "important": 0, "minor": 2], "1 critical · 2 minor", .stBlocked),
        (["critical": 0, "important": 1, "minor": 1], "1 important · 1 minor", .stBlocked),
        (["critical": 0, "important": 0, "minor": 0], "No findings", .stDone),
    ] as [([String: Int]?, String, ColorToken)])
    func securityResults(findings: [String: Int]?, text: String, tone: ColorToken) async throws {
        let content = try await Self.loaded(try DecisionFixtures.reviewData { review in
            if let findings { review["security_findings"] = findings }
        })

        #expect(content.securityResult(in: Self.en) == ReviewResult(text: text, tone: tone))
    }

    @Test("the exploratory row shows its findings, none, or the notes on the web")
    func exploratoryResults() async throws {
        let onWeb = try await Self.loaded()
        #expect(onWeb.exploratoryResult(in: Self.en) == ReviewResult(text: "See notes on the web", tone: .ink2))

        let none = try await Self.loaded(try DecisionFixtures.reviewData { $0["exploratory"] = ["count": 0, "note": NSNull()] })
        #expect(none.exploratoryResult(in: Self.en) == ReviewResult(text: "No findings", tone: .stDone))

        let two = try await Self.loaded(try DecisionFixtures.reviewData { $0["exploratory"] = ["count": 2, "note": NSNull()] })
        #expect(two.exploratoryResult(in: Self.en) == ReviewResult(text: "2 findings", tone: .stDoing))
    }

    @Test("a review that holds nothing up shows no holds-up pill")
    func holdsNothingUp() async throws {
        let content = try await Self.loaded(try DecisionFixtures.reviewData { $0["holds_up"] = [] })
        #expect(content.holdsUpLabel(in: Self.en) == nil)
    }

    @Test("each file row reads its name, folder and lines in words")
    func fileReadings() async throws {
        let content = try await Self.loaded()

        #expect(content.files.map { $0.reading(in: Self.en) } == [
            "flagged, SignInView.swift in mobile/ios/Stride/SignIn, 120 lines added, 4 lines removed",
            "SignInViewModelTests.swift in mobile/ios/StrideTests, 64 lines added, 0 lines removed",
            "Logo.png in mobile/ios/Stride/Assets.xcassets",
        ])

        let root = try await Self.loaded(try DecisionFixtures.reviewData { review in
            try Self.edit("files", at: 0, of: &review) { file in
                file["path"] = "README.md"
                file["additions"] = 1
                file["deletions"] = 1
            }
        })
        let readme = try #require(root.files.first)
        #expect(readme.reading(in: Self.en) == "flagged, README.md, 1 line added, 1 line removed")
    }

    @Test("orders flagged files first")
    func flaggedFirst() async throws {
        let data = try DecisionFixtures.reviewData { review in
            // The server sends flagged files first; the app keeps them first
            // even when an answer does not.
            try Self.edit("files", at: 0, of: &review) { file in
                file["flagged"] = false
                file["flag_reason"] = NSNull()
            }
            try Self.edit("files", at: 2, of: &review) { file in
                file["flagged"] = true
                file["flag_reason"] = "security"
            }
        }
        let content = try await Self.loaded(data)

        #expect(content.files.map(\.path) == [
            "mobile/ios/Stride/Assets.xcassets/Logo.png",
            "mobile/ios/Stride/SignIn/SignInView.swift",
            "mobile/ios/StrideTests/SignInViewModelTests.swift",
        ])
        #expect(content.files.map(\.isFlagged) == [true, false, false])
        #expect(content.hasFlaggedFiles)
    }

    @Test("a file with no stored diff does not open, and shows no counts")
    func fileWithoutDiff() async throws {
        let content = try await Self.loaded()

        try #require(content.files.count == 3)
        #expect(content.files.map(\.opens) == [true, true, false])
        #expect(content.files.map(\.additions) == [120, 64, nil])
        #expect(content.files.first?.deletions == 4)
    }

    @Test("a review with no files shows no file list")
    func noFiles() async throws {
        let content = try await Self.loaded(try DecisionFixtures.reviewData { $0["files"] = [] })

        #expect(content.files.isEmpty)
        #expect(content.hasFlaggedFiles == false)
    }

    @Test("no structured exploratory block shows See notes on the web")
    func exploratoryOnWeb() async throws {
        let content = try await Self.loaded()
        #expect(content.exploratory == .seeNotesOnWeb)
        #expect(Self.english(.reviewSeeNotesOnWeb) == "See notes on the web")

        let counted = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["exploratory"] = ["count": 2, "note": NSNull()]
        })
        #expect(counted.exploratory == .findings(2))
    }

    @Test("project checks that were not met say how many")
    func checksNotMet() async throws {
        let content = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["project_checks"] = ["met": 3, "not_met": 2, "not_applicable": 0]
        })
        #expect(content.checks == .notMet(2))

        let none = try await Self.loaded(try DecisionFixtures.reviewData { review in
            review["project_checks"] = ["met": 0, "not_met": 0, "not_applicable": 0]
        })
        #expect(none.checks == .notReported)
    }

    @Test("409 already decided shows who decided")
    func alreadyDecided() async throws {
        let model = Self.model()
        await model.load()
        #expect(model.canAct)
        // A model without a signer cannot approve; Request changes needs no
        // key, so it is live until the conflict shows.
        #expect(model.canApprove == false)
        #expect(model.canRequestChanges)
        #expect(model.canOpenOnWeb)

        model.show(Self.conflict(.alreadyDecided, status: .approved, by: "Sam Rivera"))

        #expect(model.conflict == .alreadyDecided(by: "Sam Rivera", decision: .approved, at: Self.fetched))
        #expect(model.canAct == false)
        #expect(model.canRequestChanges == false)
        // The web would open on another task once this one is decided.
        #expect(model.canOpenOnWeb == false)
        let message = ReviewConflictCopy.message(for: try #require(model.conflict))
        #expect(Self.english(message) == "Sam Rivera approved this.")
        let when = ReviewConflictCopy.when(Self.fetched, relativeTo: Self.fetched.addingTimeInterval(120), in: Self.en)
        #expect(when == "2 minutes ago")
    }

    @Test("two reviewers: the second sees what the first decided, or that someone did")
    func secondReviewer() throws {
        let changes = ReviewConflictState(Self.conflict(.alreadyDecided, status: .changesRequested, by: "Ana Lima"))
        #expect(changes == .alreadyDecided(by: "Ana Lima", decision: .changesRequested, at: Self.fetched))
        #expect(Self.english(ReviewConflictCopy.message(for: changes)) == "Ana Lima requested changes.")

        let unnamed = ReviewConflictState(Self.conflict(.alreadyDecided, status: .rejected, by: nil))
        #expect(Self.english(ReviewConflictCopy.message(for: unnamed)) == "Someone else decided this review.")
    }

    @Test(
        "a 409 for a review nobody decided shows it as gone, never as decided",
        arguments: [nil, .pending] as [Components.Schemas.ReviewState.ReviewStatusPayload.Value1Payload?]
    )
    func noLongerWaiting(
        status: Components.Schemas.ReviewState.ReviewStatusPayload.Value1Payload?
    ) async {
        let model = Self.model()
        await model.load()
        let answer = Self.conflict(.alreadyDecided, status: status, by: nil)

        model.show(answer)

        #expect(ReviewConflictState(answer) == .noLongerWaiting)
        #expect(model.state == .unavailable)
        #expect(model.conflict == nil)
        #expect(model.canAct == false)
        #expect(model.canOpenOnWeb == false)
        #expect(Self.english(ReviewConflictCopy.message(for: .noLongerWaiting)) == "This review is no longer waiting for you.")
    }

    @Test("409 resubmitted asks to reload")
    func resubmitted() async throws {
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let model = ReviewModel(taskID: 4812, api: FixtureAPI(onSend: { id, _ in
            if id == Operations.GetMyReview.id { asked.withLock { $0 += 1 } }
        }).client)
        await model.load()

        model.show(Self.conflict(.resubmitted, status: nil, by: nil))
        #expect(model.conflict == .resubmitted)
        #expect(Self.english(ReviewConflictCopy.message(for: .resubmitted)) == "The agent sent a new version. Reload to review it.")

        await model.reload()

        #expect(model.conflict == nil)
        #expect(model.state == .review)
        #expect(asked.withLock { $0 } == 2)
    }

    @Test("a review that no longer waits on the person says so")
    func unavailable() async {
        let model = Self.model(Data(#"{"error": "Not Found"}"#.utf8), statuses: [Operations.GetMyReview.id: 404])

        await model.load()

        #expect(model.state == .unavailable)
        #expect(model.content == nil)
    }

    @Test("offline reads the cached review, and with nothing saved says so")
    func offline() async throws {
        let container = try TemporaryContainer()
        let cache = Cache(container: container.url, now: { Self.fetched })
        let online = ReviewModel(taskID: 4812, api: FixtureAPI().client, cache: cache, now: { Self.fetched })
        await online.load()
        #expect(online.offlineBanner == nil)

        let unreachable = FixtureAPI(unreachable: [Operations.GetMyReview.id]).client
        let offline = ReviewModel(taskID: 4812, api: unreachable, cache: cache)
        await offline.load()
        #expect(offline.state == .review)
        #expect(offline.content?.identifier == "W101")
        #expect(offline.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
        #expect(offline.canAct == false)

        let other = ReviewModel(taskID: 9999, api: unreachable, cache: cache)
        await other.load()
        #expect(other.state == .nothingSaved)
        withExtendedLifetime(container) {}
    }

    @Test("a refresh error keeps the review shown")
    func refreshErrorKeeps() async {
        let isOffline = OSAllocatedUnfairLock(initialState: false)
        let model = ReviewModel(
            taskID: 4812,
            api: FixtureAPI(isOffline: { isOffline.withLock { $0 } }).client,
            now: { Self.fetched }
        )
        await model.load()

        isOffline.withLock { $0 = true }
        await model.load()

        #expect(model.content?.identifier == "W101")
        #expect(model.lastLoadFailed)
        #expect(model.offlineBanner == OfflineBannerContent(fetchedAt: Self.fetched))
    }

    @Test("the router opens a review from the queue with its own model")
    func routerModel() {
        let router = AppRouter(api: FixtureAPI().client)
        let model = router.reviewModel(for: 4818, on: .review)

        #expect(model.taskID == 4818)
        #expect(model.state == .loading)
    }

    private static let en = Locale(identifier: "en")

    private static func english(_ resource: LocalizedStringResource) -> String {
        resource.resolved(in: Locale(identifier: "en"))
    }

    private static func conflict(
        _ error: Components.Schemas.ReviewConflict._ErrorPayload.Value1Payload,
        status: Components.Schemas.ReviewState.ReviewStatusPayload.Value1Payload?,
        by name: String?
    ) -> Components.Schemas.ReviewConflict {
        DecisionFixtures.conflict(error, status: status, by: name, at: fetched)
    }
}
