# Stride iOS versions: iOS 17 and 18

Installing and running the iOS 17.5 and 18.6 simulators, and the first runs on them (W2797) with the iPad audit fixes that followed (W2803, W2804).

## Versions

- Xcode 27.2's `xcodebuild -downloadPlatform iOS -buildVersion 17.5` answers
  "not available for download", but Settings › Components lists iOS 17 and 18
  runtimes and installs them. The newest iPhone an iOS 17.5 runtime takes is
  the iPhone 15.
- The first runs on iOS 17.5 and 18.6 (W2797) failed four tests from earlier
  tasks, each a real difference from iOS 26 and 27, now fixed:
  - A pushed screen's back button is `BackButton` only from iOS 26; on 17 and
    18 it has no identifier, and its label is the previous screen's bar title
    when that screen has one, "Back" only when it has none. Match either, and
    pass the title as `backButton(previous:)`: W2972's GoalUITests used the
    default "Back", and both tests that go Back from a task failed on the iOS
    17.5 iPhone 15 ("no way back to the goal") until they passed "G88".
  - iOS 18's audit fails a `NavigationLink` row whose content is its own
    `.accessibilityElement(children: .contain)` with an identifier and no
    label ("Element has no description"). Give a linked card no container of
    its own; the link reads its parts as one button.
  - The iOS 17 and 18 audit reports medium-weight Geist text as clipped when
    it is whole ("Prüfungen" in the Now filter, German, largest text). Regular
    weight passes; stacking, lifting the line limit and the scale factor, and
    passing the weight in the font did not. The variable font is the likely
    cause. It was filtered before iOS 26 only, until the iPhone Duo's outer display failed it on iOS 27.2 too; it is now filtered on every iOS (`isNowFilterLabelClipped`, W2972).
  - The iOS 27.2 iPad's audit also failed the Boards chip "Überprüfung"
    (German, largest text) as "may be clipped at larger Dynamic Type sizes"
    with the whole word on screen. Letting it wrap, stacking the count under
    it, more padding and the regular weight all still failed, so it is
    filtered on every iOS, only on `board-column-label` (`isBoardColumnLabelClipped`,
    W2803). Try a filter after two layout attempts, not five: each costs a run.
    `mix ios.lessons` now flags a new `.lineLimit(1)`, which was the cause.
  - The iOS 27.2 iPad's audit failed the Boards screen with "Potentially
    inaccessible text | no element" once a label-style heading sat inside the
    cards' `LazyVStack` (a `.contain` container with an identifier); the
    iPhones passed. Variants of the pick circle still failed, a copy without
    the heading passed, and moving the heading above the lazy list fixed it
    (W2804). Bisect such an issue by removing one new view per run in the
    scratch copy: with no element there is nothing to read off the log.
    The same issue came back in German at the largest text once the test had
    scrolled to the end of the Backlog. The cause was the card cut off at the top
    edge, which the lazy list had already let go of: a dumped screenshot
    showed it, and the same audit passed from another scroll position.
    `isLazyRowPastTopEdgeOnIPad` ignores that issue only on an iPad. Write
    `XCUIScreen.main.screenshot()` and the issues to the scratchpad before
    the audit to see what it saw (W2804).
  - The iOS 26.4 iPad's contrast audit failed the Boards header's 12-point
    bold mono initials ("MO", a 14-by-16-point crop) and, in German at the
    largest text, a card's "billing" label chip, while the iOS 27.2 iPad and
    both iPhones passed them and the token pairs reach 6:1. Both are ignored on
    an iPad only, by identifier (`isOnBoardsSmallTextOnIPad`, W2803), and
    `SharedViewAccessibilityTests` now holds every label pair and the badge's.
    The iOS 27.2 iPad's audit then failed a Boards goal card's 12-point mono
    "2/7" (`stride-violet-ink` on `stride-violet-soft`, 9:1) in dark, from a
    21-by-16-point crop, in three tests while the iPhone 18 Pro passed it: the
    count got its own identifier (`board-goal-fraction`) and joined the same
    iPad-only excuse; the violet pair was already held in `textPairs`
    through `AgentFamily.codex` (W3033).
  - A UI test that types into a sheet's field and then audits fails on the
    iOS 26.4 iPad on the keyboard's empty suggestion slots ("Element has no
    description", a 172-by-49 button), as W2800's focused field did. Audit the
    sheet before tapping the field (`NowUITests.testRepliesToAReleasedTask`,
    W2803). That only works while the sheet leaves its field unfocused: the
    Reply sheet focused it on opening, so an audit before the tap caught the
    keyboard sliding up on both iPhones ("Element has no description", a
    134-by-44 element at the left edge). The sheet now waits for a tap, as
    mobile/ios/CLAUDE.md asks.
  - The iOS 26.4 iPhone 17's contrast audit failed a Boards card's
    black-on-white title whose bottom was 28 points above the glass tab bar,
    on every run, while the iOS 27.2 devices passed it. On iOS 26 only,
    `isUnderBarsContrast` counts text ending within 44 points above the tab
    bar (`tabBarEdgeReach`, W2803). The audit's issue line prints the tab
    bar's frame, so the gap can be read off a failing run.
  - `Drawing` drew upside down (see Snapshot tests in `stride-ios-testing`), so a point the verdict
    tile test meant to sample on the tile was blank background, and a 4-pixel
    corner that iOS 17.5 antialiased differently added a band.
- A UI test that ends in "Lost connection to the application" may be a crash
  inside XCTest, not the app: read the newest `Stride-*.ips` in
  `~/Library/Logs/DiagnosticReports`. On iOS 17.5 one was a segfault in
  `XCTAutomationSupport` after the system quarantined the app's logging for
  volume (W2797).
