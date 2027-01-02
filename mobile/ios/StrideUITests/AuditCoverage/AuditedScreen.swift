import Foundation

// The typed list of which UI test audits each screen and each stub state
// (W3029). It is plain Foundation, with no XCTest and no app type, so both
// test targets build it: `StrideTests/AuditCoverageTests` checks every
// route, sheet, tab and stub state the app has maps to an entry here, and
// `AccessibilityAuditUITests.testEveryAuditedTestExists` checks every test
// named here exists. Give a new screen a case and a `ScreenAudit`, and a new
// stub state a `StubAudit`, in the change that adds it. One type to a
// file, all in this folder, which `project.yml` adds to `StrideTests`.

/// Each screen and sheet the app shows. A screen that differs on an iPad,
/// such as the review workspace or the status columns, has its own case.
enum AuditedScreen: String, CaseIterable, Sendable {
    case signIn
    case updateRequired
    case nowTab
    case reviewTab
    case boardsTab
    case agentsTab
    case targetsList
    case goalsList
    case reply
    case attempt
    case newTask
    case settings
    case timeZoneList
    case signOutQuestion
    case notify
    case task
    case review
    case requestChanges
    case reviewFile
    case goal
    case target
    case board
    case reviewWorkspace
    case statusColumns
    /// A task opened from the goal beside the status columns, as a sheet.
    case taskSheet
}

extension AuditedScreen {
    /// One entry per screen; `AuditCoverageTests` fails on a screen with
    /// none or with two.
    static let audits: [ScreenAudit] = [
        ScreenAudit(
            screen: .signIn,
            bothAppearances: AuditedTest("AccessibilityAuditUITests", "testSignInPassesTheAuditInBothAppearances"),
            largestGerman: AuditedTest("SignInUITests", "testFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .updateRequired,
            bothAppearances: AuditedTest("UpdateRequiredUITests", "testPassesTheAuditInBothAppearances"),
            largestGerman: AuditedTest("UpdateRequiredUITests", "testFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .nowTab,
            bothAppearances: AuditedTest("ShellUITests", "testEachTabOpensWithVoiceOverLabels"),
            largestGerman: AuditedTest("ShellUITests", "testTabsFitTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .reviewTab,
            bothAppearances: AuditedTest("ShellUITests", "testEachTabOpensWithVoiceOverLabels"),
            largestGerman: AuditedTest("ShellUITests", "testTabsFitTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .boardsTab,
            bothAppearances: AuditedTest("BoardsUITests", "testShowsTheBoardWithItsPickerChipsAndCards"),
            largestGerman: AuditedTest("BoardsUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .agentsTab,
            bothAppearances: AuditedTest("ShellUITests", "testEachTabOpensWithVoiceOverLabels"),
            largestGerman: AuditedTest("AgentsUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .targetsList,
            bothAppearances: AuditedTest("AgentsUITests", "testTargetsShowEachTargetAndEachOneOpens"),
            largestGerman: AuditedTest("AgentsUITests", "testTargetsReadInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .goalsList,
            bothAppearances: AuditedTest("GoalsUITests", "testShowsTheFiltersAndTheOpenGoals"),
            largestGerman: AuditedTest("GoalsUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .reply,
            bothAppearances: AuditedTest("AccessibilityAuditUITests", "testTheReplySheetPassesTheAuditInBothAppearances"),
            largestGerman: AuditedTest("AccessibilityAuditUITests", "testAReplyFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .attempt,
            bothAppearances: AuditedTest("AccessibilityAuditUITests", "testTheLastAttemptPassesTheAuditInBothAppearances"),
            largestGerman: AuditedTest("AccessibilityAuditUITests", "testTheLastAttemptFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .newTask,
            bothAppearances: AuditedTest("CaptureUITests", "testNewTaskPassesTheAuditInBothAppearances"),
            largestGerman: AuditedTest("CaptureUITests", "testFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .settings,
            bothAppearances: AuditedTest("SettingsUITests", "testShowsTheSettingsInBothAppearances"),
            largestGerman: AuditedTest("SettingsUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .timeZoneList,
            bothAppearances: AuditedTest("AccessibilityAuditUITests", "testEveryScreenPassesTheAudit"),
            largestGerman: AuditedTest("AccessibilityAuditUITests", "testTheTimeZoneListFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .signOutQuestion,
            bothAppearances: AuditedTest("AccessibilityAuditUITests", "testEveryScreenPassesTheAudit"),
            largestGerman: AuditedTest("AccessibilityAuditUITests", "testSignOutAsksInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .notify,
            bothAppearances: AuditedTest("NotifyUITests", "testShowsOnceSignedInWithDecisionsOnlyChosen"),
            largestGerman: AuditedTest("NotifyUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .task,
            bothAppearances: AuditedTest("TaskUITests", "testShowsTheSpecOfAnArchivedTask"),
            largestGerman: AuditedTest("TaskUITests", "testOpensAtTheCommentsAtTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .review,
            bothAppearances: AuditedTest("ReviewUITests", "testOpensAFlaggedFileFromTheFilesList"),
            largestGerman: AuditedTest("ReviewUITests", "testAPlanThatLapsedFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .requestChanges,
            bothAppearances: AuditedTest("RequestChangesUITests", "testAPlanThatLapsedOffersThePlans"),
            largestGerman: AuditedTest("RequestChangesUITests", "testFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .reviewFile,
            bothAppearances: AuditedTest("DiffUITests", "testShowsTheHeaderAndAuditsBothAppearances"),
            largestGerman: AuditedTest("DiffUITests", "testFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .goal,
            bothAppearances: AuditedTest("GoalUITests", "testShowsTheGoalWithItsTasksByColumn"),
            largestGerman: AuditedTest("GoalUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .target,
            bothAppearances: AuditedTest("TargetUITests", "testShowsTheTargetWithItsRiskProgressAndGoals"),
            largestGerman: AuditedTest("TargetUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .board,
            bothAppearances: AuditedTest("BoardsUITests", "testShowsTheBoardWithItsPickerChipsAndCards"),
            largestGerman: AuditedTest("BoardsUITests", "testReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .reviewWorkspace,
            bothAppearances: AuditedTest("ReviewWorkspaceUITests", "testAuditsTheWorkspaceInBothAppearances"),
            largestGerman: AuditedTest("ReviewWorkspaceUITests", "testFitsTheLargestTextInGerman")
        ),
        ScreenAudit(
            screen: .statusColumns,
            bothAppearances: AuditedTest("StatusColumnsUITests", "testAGoalOpensBesideTheList"),
            largestGerman: AuditedTest("StatusColumnsUITests", "testAGoalBesideTheListReadsInGermanAtTheLargestText")
        ),
        ScreenAudit(
            screen: .taskSheet,
            bothAppearances: AuditedTest("StatusColumnsUITests", "testATaskOpensAsASheetOverTheGoal"),
            largestGerman: AuditedTest("StatusColumnsUITests", "testATaskSheetOverTheGoalReadsInGermanAtTheLargestText")
        ),
    ]

    /// One entry per stub state; `AuditCoverageTests` builds the states the
    /// app's stub types name and fails on one missing here and in
    /// `notStates`, or in both.
    static let stubAudits: [StubAudit] = [
        StubAudit(state: "-StrideStubSignIn allow", test: AuditedTest("SignInUITests", "testSignsInThroughAStubAuthorizationPage")),
        StubAudit(state: "-StrideStubSignIn cancel", test: AuditedTest("SignInUITests", "testCancelReturnsToTheScreenWithNoError")),
        StubAudit(state: "-StrideStubSignIn locked", test: AuditedTest("SignInUITests", "testAPersonWithoutTheOrganizationPlanSeesTheLockedPanel")),
        StubAudit(state: "-StrideStubSignIn offline", test: AuditedTest("SignInUITests", "testANetworkErrorShowsTheRetryMessage")),
        StubAudit(state: "-StrideStubApproval match", test: AuditedTest("ReviewUITests", "testApprovingShowsTheToastAndNextOpensTheNextReview")),
        StubAudit(state: "-StrideStubApproval nomatch", test: AuditedTest("ReviewUITests", "testAFaceThatDoesNotMatchLeavesTheReviewOpen")),
        StubAudit(state: "-StrideStubApproval passcode", test: AuditedTest("ReviewUITests", "testAProblemSaysWhyAndCloses")),
        StubAudit(state: "-StrideStubBoards empty", test: AuditedTest("BoardsUITests", "testSaysWhenAColumnIsEmpty")),
        StubAudit(state: "-StrideStubBoards gone", test: AuditedTest("BoardsUITests", "testSaysWhenABoardGoes")),
        StubAudit(state: "-StrideStubBoards goal", test: AuditedTest("PromoteUITests", "testPickingAGoalMovesItsTasksToReady")),
        StubAudit(state: "-StrideStubBoards goal-too-large", test: AuditedTest("PromoteUITests", "testAGoalTooLargeMovesNothingAndSaysSo")),
        StubAudit(state: "-StrideStubCapture offline", test: AuditedTest("CaptureUITests", "testWaitsForAConnectionOffline")),
        StubAudit(state: "-StrideStubCapture refuse-title", test: AuditedTest("AccessibilityAuditUITests", "testARefusedTitleFitsTheLargestTextInGerman")),
        StubAudit(state: "-StrideStubGoal open", test: AuditedTest("GoalUITests", "testShowsTheGoalWithItsTasksByColumn")),
        StubAudit(state: "-StrideStubGoal empty", test: AuditedTest("GoalUITests", "testAGoalWithNoTasksShowsEmptyGroups")),
        StubAudit(state: "-StrideStubGoal gone", test: AuditedTest("GoalUITests", "testAGoneGoalShowsNoDetailAndGoesToGoals")),
        StubAudit(state: "-StrideStubGoal rug", test: AuditedTest("GoalUITests", "testAGoalArchivedWhileOpenGoesOnRefresh")),
        StubAudit(state: "-StrideStubGoals empty", test: AuditedTest("GoalsUITests", "testAnEmptyFilterShowsItsEmptyState")),
        StubAudit(state: "-StrideStubNotify grant", test: AuditedTest("NotifyUITests", "testShowsOnceSignedInWithDecisionsOnlyChosen")),
        StubAudit(state: "-StrideStubNotify fail", test: AuditedTest("NotifyUITests", "testAFailedSaveKeepsThePromptAndSaysSo")),
        StubAudit(state: "-StrideStubNotify notnow", test: AuditedTest("SettingsUITests", "testTurnOnNotificationsBecomesTheLinkOnceAnswered")),
        StubAudit(state: "-StrideStubOpenReview review", test: AuditedTest("ReviewUITests", "testOpensAFlaggedFileFromTheFilesList")),
        StubAudit(state: "-StrideStubOpenReview changes", test: AuditedTest("RequestChangesUITests", "testAPlanThatLapsedOffersThePlans")),
        StubAudit(state: "-StrideStubOpenReview kept", test: AuditedTest("RequestChangesUITests", "testAKeptNoteFillsTheSheetAndCanBeSent")),
        StubAudit(state: "-StrideStubOpenTask top", test: AuditedTest("TaskUITests", "testOpensAtItsTopInBothAppearances")),
        StubAudit(state: "-StrideStubOpenTask comments", test: AuditedTest("TaskUITests", "testOpensAtTheCommentsAtTheLargestTextInGerman")),
        StubAudit(state: "-StrideStubOpenTask decided", test: AuditedTest("TaskUITests", "testADecidedReviewsTaskSaysSo")),
        StubAudit(state: "-StrideStubOpenTask archived", test: AuditedTest("TaskUITests", "testShowsTheSpecOfAnArchivedTask")),
        StubAudit(state: "-StrideStubOpenTask bare", test: AuditedTest("TaskUITests", "testABareTaskShowsItsEmptyLines")),
        StubAudit(state: "-StrideStubOpenTask gone", test: AuditedTest("TaskUITests", "testAGoneTaskOffersTheWeb")),
        StubAudit(state: "-StrideStubPlanRequired planRequired", test: AuditedTest("ReviewUITests", "testAPlanThatLapsedOffersThePlans")),
        StubAudit(state: "-StrideStubPlanRequired forbidden", test: AuditedTest("ReviewUITests", "testAnAccessThatWentSaysNotAllowedWithNoPlans")),
        StubAudit(state: "-StrideStubPlanRequired gone", test: AuditedTest("ReviewUITests", "testAReviewThatLeftTheQueueShowsItGone")),
        StubAudit(state: "-StrideStubReviewWorkspace large", test: AuditedTest("ReviewWorkspaceUITests", "testAuditsTheWorkspaceInBothAppearances")),
        StubAudit(state: "-StrideStubReviewWorkspace empty", test: AuditedTest("ReviewWorkspaceUITests", "testAnEmptyQueueShowsTheEmptyDetail")),
        StubAudit(state: "-StrideStubReviewWorkspace last", test: AuditedTest("ReviewWorkspaceUITests", "testDecidingTheLastReviewEmptiesTheWorkspace")),
        StubAudit(state: "-StrideStubSettings fail", test: AuditedTest("SettingsUITests", "testTheStatesTheFixturesNeverReach")),
        StubAudit(state: "-StrideStubSettings offline", test: AuditedTest("SettingsUITests", "testTheStatesTheFixturesNeverReach")),
        StubAudit(state: "-StrideStubSettings cached", test: AuditedTest("SettingsUITests", "testOfflineSettingsShowButCannotChange")),
        StubAudit(state: "-StrideStubSettings plan", test: AuditedTest("SettingsUITests", "testTheStatesTheFixturesNeverReach")),
        StubAudit(state: "-StrideStubTarget open", test: AuditedTest("TargetUITests", "testShowsTheTargetWithItsRiskProgressAndGoals")),
        StubAudit(state: "-StrideStubTarget viewer", test: AuditedTest("TargetUITests", "testAViewerOpensATargetFromTargets")),
        StubAudit(state: "-StrideStubTarget notFound", test: AuditedTest("TargetUITests", "testTheNotFoundStateShowsTheNewCopyInLightAndDark")),
        StubAudit(state: "-StrideStubTarget noGoals", test: AuditedTest("TargetUITests", "testATargetWithNoGoalsShowsTheEmptyLine")),
        StubAudit(state: "-StrideStubTarget slipOnly", test: AuditedTest("TargetUITests", "testASlippedEstimateAloneShowsTheBoxWithoutGoals")),
        StubAudit(state: "-StrideStubTarget archived", test: AuditedTest("TargetUITests", "testAnArchivedTargetShowsArchivedBesideItsStatus")),
        StubAudit(state: "-StrideStubTargets closed", test: AuditedTest("AgentsUITests", "testATargetThatDoesNotOpenStaysOnTargets")),
        StubAudit(state: "-StrideStubTargets archived", test: AuditedTest("AgentsUITests", "testAnArchivedTargetsRowReadsArchived")),
        StubAudit(state: "-StrideUpdateRequired", test: AuditedTest("UpdateRequiredUITests", "testShowsUpdateRequiredWithALinkToTheAppStore")),
        StubAudit(state: "-StrideStubLargeReview", test: AuditedTest("LargeChangeUITests", "testTheWebButtonOpensTheReviewOnTheWeb")),
        StubAudit(state: "-StrideStubAgents", test: AuditedTest("AgentsUITests", "testAChannelUpdateChangesARowsLight")),
        StubAudit(state: "-StrideStubOlderAgents", test: AuditedTest("AgentsUITests", "testTheLineOpensAndClosesTheOlderAgents")),
        StubAudit(state: "-StrideStubOpenSettings", test: AuditedTest("SettingsUITests", "testShowsTheSettingsInBothAppearances")),
    ]

    /// The launch arguments that change how the app runs or is laid out,
    /// and the stub states that show nothing another state does not, such as
    /// `-StrideStubNotify deny`: none has a state of its own to audit.
    static let notStates: [NotAState] = [
        NotAState(argument: "-StrideStubNoAnimations", reason: "turns the animations off; every plain run uses it"),
        NotAState(argument: "-StrideStubNarrowLyingDown", reason: "lays the shell out compact on its side; the tab screens are audited"),
        NotAState(argument: "-StrideStubWideLyingDown", reason: "lays a phone out regular on its side; the sidebar screens are audited"),
        NotAState(argument: "-StrideStubHoldDecision", reason: "holds a request for changes through a fold; the sheet is audited"),
        NotAState(argument: "-StrideStubOpenURL", reason: "hands a link to the app; the screen it opens is audited"),
        NotAState(argument: "-StrideStubNotify deny", reason: "the prompt closes as it does for grant; nothing new shows"),
    ]

    /// Every test the lists name, once each.
    static var namedTests: Set<AuditedTest> {
        Set(audits.flatMap { [$0.bothAppearances, $0.largestGerman] } + stubAudits.map(\.test))
    }
}
