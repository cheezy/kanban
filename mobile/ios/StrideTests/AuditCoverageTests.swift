import Foundation
import StrideKit
import Testing

@testable import Stride

/// Every screen, sheet, tab and stub state the app has names a UI test that
/// audits it (W3029). Each switch below lists the app's own cases with no
/// `default`, so a new route, sheet, tab, Agents side or root screen fails
/// the build here until it is given an `AuditedScreen`; each
/// `AuditedScreen` then needs a `ScreenAudit` in
/// `StrideUITests/AuditCoverage/AuditedScreen.swift` naming its test in
/// both appearances and its test in German at the largest text, and each
/// stub state the stub types list needs a `StubAudit` or a `NotAState`.
/// `AccessibilityAuditUITests.testEveryAuditedTestExists` checks the named
/// tests exist.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AuditCoverageTests {
    // MARK: Screens

    @Test("each screen names its audited tests exactly once", arguments: AuditedScreen.allCases)
    func screenHasOneAudit(screen: AuditedScreen) {
        let count = AuditedScreen.audits.count { $0.screen == screen }
        #expect(count == 1, "\(screen.rawValue) has \(count) audit entries, not one")
    }

    @Test("a screen's largest-text test is a German one", arguments: AuditedScreen.audits.map(\.screen))
    func largestTextTestIsGerman(screen: AuditedScreen) throws {
        let audit = try #require(AuditedScreen.audits.first { $0.screen == screen })
        #expect(audit.largestGerman.method.contains("German"), "\(screen.rawValue): \(audit.largestGerman) is not a German test")
        #expect(audit.bothAppearances != audit.largestGerman, "\(screen.rawValue) names one test for both checks")
    }

    /// Every screen the app's cases open has an audit through
    /// `screenHasOneAudit`, since each mapping below returns an
    /// `AuditedScreen`; this is the other way round: no audited screen is
    /// one the app's cases never reach, unless it opens over one they do.
    @Test("each audited screen is one the app's cases reach", arguments: AuditedScreen.allCases)
    func screenIsReached(screen: AuditedScreen) throws {
        let reached = try Self.reachedScreens()
        let shown = Self.parent(of: screen) ?? screen
        #expect(reached.contains(shown), "\(screen.rawValue) is not a screen any route, tab, sheet or root screen opens")
    }

    // MARK: Stub states

    @Test("each stub state is audited or named as no state, never both", arguments: Self.stubStates)
    func stubStateIsCovered(state: String) {
        let audited = AuditedScreen.stubAudits.count { $0.state == state }
        let excused = AuditedScreen.notStates.count { $0.argument == state }
        #expect(audited + excused == 1, "\(state) has \(audited) audited tests and \(excused) reasons, not one of either")
    }

    @Test(
        "every listed stub state is one the app has",
        arguments: AuditedScreen.stubAudits.map(\.state) + AuditedScreen.notStates.map(\.argument)
    )
    func listedStateExists(listed: String) {
        #expect(Self.stubStates.contains(listed), "\(listed) is not a stub state the app has")
    }

    // MARK: The app's cases

    /// One route of each case.
    nonisolated static let sampleRoutes: [AppRoute] = [
        .task(TaskTarget(taskID: 1, boardID: 1)),
        .review(1),
        .reviewFile(ReviewFileTarget(taskID: 1, index: 0, filesVersion: "v1", files: [])),
        .goal(1),
        .target(1),
        .board("Mobile"),
    ]

    static func screen(for route: AppRoute) -> AuditedScreen {
        switch route {
        case .task: .task
        case .review: .review
        case .reviewFile: .reviewFile
        case .goal: .goal
        case .target: .target
        case .board: .board
        }
    }

    /// One root screen of each case.
    static func sampleRoots(sourceLocation: SourceLocation = #_sourceLocation) throws -> [RootScreen] {
        let url = try #require(URL(string: "https://apps.apple.com/app/id1"), sourceLocation: sourceLocation)
        return [.updateRequired(url), .signIn, .waiting, .shell]
    }

    /// The tab's first screen in a compact width and, where it differs,
    /// beside an iPad's sidebar.
    static func screens(for tab: AppTab) -> [AuditedScreen] {
        switch tab {
        case .now: [.nowTab]
        case .review: [.reviewTab, .reviewWorkspace]
        case .boards: [.boardsTab]
        case .agents: [.agentsTab, .statusColumns]
        }
    }

    /// The screen each side of the Agents tab's switch shows.
    static func screen(for side: AgentsSide) -> AuditedScreen {
        switch side {
        case .agents: .agentsTab
        case .targets: .targetsList
        case .goals: .goalsList
        }
    }

    static func screen(for sheet: ShellSheet) -> AuditedScreen {
        switch sheet {
        case .newTask: .newTask
        case .settings: .settings
        case .notify: .notify
        }
    }

    /// Every screen the app's cases open: one route of each case, each
    /// tab's screens, each side of the Agents tab, each shell and Now sheet
    /// and each root screen.
    static func reachedScreens(sourceLocation: SourceLocation = #_sourceLocation) throws -> Set<AuditedScreen> {
        let routes = sampleRoutes.map(screen(for:))
        let tabs = AppTab.allCases.flatMap(screens(for:))
        let sides = AgentsSide.allCases.map(screen(for:))
        let shellSheets = ShellSheet.allCases.map(screen(for:))
        // `NowSheet`'s cases hold models, so its screens are named here and
        // its switch below fails the build on a case this does not map.
        let nowSheets: [AuditedScreen] = [.reply, .attempt]
        let roots = try sampleRoots(sourceLocation: sourceLocation).compactMap(screen(for:))

        return Set(routes + tabs + sides + shellSheets + nowSheets + roots)
    }

    /// The screen a list, question or sheet opens over, for the audited
    /// screens no app case names on its own, or nil for one a case opens.
    /// No `default`: a new audited screen fails the build here until it
    /// says which.
    static func parent(of screen: AuditedScreen) -> AuditedScreen? {
        switch screen {
        case .timeZoneList, .signOutQuestion: .settings
        case .requestChanges: .review
        // `StatusColumns.sheetTask` is a task target, not a case.
        case .taskSheet: .statusColumns
        case .signIn, .updateRequired, .nowTab, .reviewTab, .boardsTab, .agentsTab, .targetsList, .goalsList,
            .reply, .attempt, .newTask, .settings, .notify, .task, .review, .reviewFile, .goal, .target, .board, .reviewWorkspace,
            .statusColumns:
            nil
        }
    }

    /// A Now card's sheet's screen. Its cases hold models, so the test
    /// cannot list them; the switch, with no `default`, fails the build when
    /// `NowSheet` gains one this file does not map.
    static func screen(for sheet: NowSheet) -> AuditedScreen {
        switch sheet {
        case .reply: .reply
        case .attempt: .attempt
        }
    }

    /// The window's screen, or nil for the wait while the sign-in is
    /// checked, which shows only the background.
    static func screen(for root: RootScreen) -> AuditedScreen? {
        switch root {
        case .updateRequired: .updateRequired
        case .signIn: .signIn
        case .waiting: nil
        case .shell: .nowTab
        }
    }

    /// Every stub state the debug stubs name: each case after its argument,
    /// and the flags alone. The list is written by hand, since Swift cannot
    /// list a module's types: a new stub type is added here too, or its
    /// states are never checked.
    nonisolated static var stubStates: [String] {
        func states<Stub: RawRepresentable & CaseIterable>(_: Stub.Type, _ argument: String) -> [String]
        where Stub.RawValue == String {
            Stub.allCases.map { "\(argument) \($0.rawValue)" }
        }

        return states(StubSignIn.self, SignInModel.stubSignInArgument)
            + states(StubApprovalSigning.self, StubApprovalSigning.argument)
            + states(StubBoards.self, StubBoards.argument)
            + states(StubCapture.self, StubCapture.argument)
            + states(StubGoal.self, StubGoal.argument)
            + states(StubGoals.self, StubGoals.argument)
            + states(StubNotify.self, StubNotify.argument)
            + states(StubOpenReview.self, StubOpenReview.argument)
            + states(StubOpenTask.self, StubOpenTask.argument)
            + states(StubPlanRequired.self, StubPlanRequired.argument)
            + states(StubReviewWorkspace.self, StubReviewWorkspace.argument)
            + states(StubSettings.self, StubSettings.argument)
            + states(StubTarget.self, StubTarget.argument)
            + states(StubTargets.self, StubTargets.argument)
            + [
                AppUpdateState.updateRequiredArgument,
                StubAgents.argument,
                StubOlderAgents.argument,
                StubLargeReview.argument,
                StubOpenSettings.argument,
                StubNoAnimations.argument,
                StubNarrowLyingDown.argument,
                StubNarrowLyingDown.wideArgument,
                StubHoldDecision.argument,
                StubOpenURL.argument,
            ]
    }
}
