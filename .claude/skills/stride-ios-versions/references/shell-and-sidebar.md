# Stride iOS versions: tabs, sidebar and split view

The tab bar, the iPad sidebar and the split views: how XCUI sees them and the SwiftUI quirks behind them.

## Versions

- On an iPad `app.navigationBars.buttons.firstMatch` can be the sidebar
  toggle, not Back. Match the back button by `identifier == 'BackButton'` or
  its label (W2796).
- On the iPhone Duo's outer display (iOS 27.2) a pushed screen keeps its
  `NavigationBar` along the top, with the title, but draws the back button
  in the right-edge column above the tabs, a 38-point `BackButton` inside a
  `Toolbar` element, not inside the bar. Seven tests that waited for
  `navigationBars.buttons.matching(identifier: "BackButton")` failed with
  "no way back" (the xcresult's UI hierarchy showed where it was). `XCUIApplication.backButton(previous:)`
  in `StubSignIn.swift` looks for `BackButton` among all the app's buttons
  from iOS 26, and keeps the label match inside `navigationBars` for iOS 17
  and 18 (W2972).
- The iPad (A16) shows the split view's sidebar upright and on its side, and
  iOS 27's audit fails the contrast of one sidebar row title or another from
  run to run (the Now row with its count on its side, the Review row upright),
  as iOS 26 did in dark; `isOnSidebarRow` ignores only the titles and the
  count, whose token pairs a unit test holds. An `.accessibilityHidden` text
  still shows in XCUI's tree and in audit issues. Dump the issues'
  identifiers in a scratch copy before writing an ignore, rather than
  guessing from the element screenshot (W2793).
- An iPadOS sidebar `List(selection:)` sometimes fills the selected row with
  the tint and draws white text on it, and other times greys it, so the audit
  passes one run and fails the next. In dark the tint `stride-orange-ink` is
  light, and white on it is about 1.6:1. Draw the selection yourself, as the
  design's `.side a.on` does: rows as plain buttons, `stride-orange-ink` on a
  `stride-orange-soft` row background, and the `.isSelected` trait (W2790).
- On iOS 26 and 27 a tab bar item reports its SF Symbol name ("tray") as its
  identifier, so find a tab by its label, matching the start because Now's label
  may carry the badge (W2790).
- A `NavigationSplitView` sidebar row is a `Cell` with no label; its text is a
  child `StaticText` (with the badge as its value). Find it with
  `app.cells.staticTexts`, and a phone's tab with `app.tabBars.buttons`
  (W2790).
- In a sidebar, a list `.badge` fails the contrast audit on the selected row
  (faint as standard, white on red with `.badgeProminence(.increased)`). On a
  row that is not selected the audit also fails any count drawn in it (black on
  grey, and an ink-on-surface pill alike), and the row's own `StaticText`, whose
  frame is the whole cell; a longer settle changed nothing, and
  `.accessibilityHidden` does not keep the count out of the audit. `AppShell`
  draws an ink-on-surface pill (`sidebar-count`), gives the tab's label the
  count as its `accessibilityValue`, and `ShellUITests.ignoringSidebarContrast`
  ignores contrast only on that pill and on the `sidebar-tab` row with a
  value, selected or not: on iOS 27.2 the selected Now row fails too. On iOS
  26.4 in dark the audit also fails a plain unselected row (white on near
  black) below the selected one, though 27.2 passes it and a 2-second settle
  changed nothing, so that ignore checks `UIDevice.current.systemVersion` and
  `XCUIDevice.shared.appearance`. CI runs iOS 26, so run a new UI audit on the
  26.4 simulators in both appearances (W2790).
- While a split view's detail column shows its navigation bar, the contrast
  audit fails the sidebar's selected row even without a count. But hiding the
  detail bar always leaves no way back once the sidebar toggle hides the
  sidebar, since the toggle then lives in that bar. `AppShell` binds
  `columnVisibility` (start it at `.all`: `.automatic` starts an upright iPad
  with the sidebar hidden) and shows the detail bar (`showsDetailBar`) only
  while it is `.detailOnly` (W2790). Combining the row with `.accessibilityElement(children:
  .combine)` moved the "text clipped" report to an element without the
  identifier (W2790).
- The audit's Dynamic Type pass reports a sidebar row as "Text clipped" on
  every run, though the same rows at the largest size pass. `ShellUITests`
  ignores `.textClipped` on the `sidebar-tab` identifier only (W2790).
- A tab's first screen in a split view's detail column takes only the width of
  its content, so its background is a narrow strip and its title centred: give
  the content `.frame(maxWidth: .infinity, alignment: .leading)`, as `TabRoot`
  does (W2790).
- A `SignInModel` built with `phase: .starting` and no services moves itself to
  signed out as soon as the root view's task runs; a drawing that needs the
  blank screen uses `.signedIn(.checking)` (W2790).
- A key path cannot use `Dictionary`'s `subscript(_:default:)`, so
  `$model.paths[tab, default: []]` does not compile; give the state a type with
  a plain subscript, as `TabPaths` does (W2790).
- A three-column `NavigationSplitView` started at `.automatic` showed the
  detail column alone on an upright iPad (A16, iOS 27.2), with the sidebar
  and the list hidden; `.doubleColumn` with `.navigationSplitViewStyle(.balanced)`
  shows the list beside the detail upright. A visibility set once at
  `.doubleColumn` showed all three lying down on one iPad run and kept the
  sidebar hidden on the next, so `StatusSplitView` sets it from the window's
  shape with `onGeometryChange` (`ShellLayout.statusColumns(for:)`). A UI
  test that turns the iPad and launches at once gets an upright window
  first: the split view is built at `.doubleColumn`, the shape turns to
  `.all`, and 12 ms later the split view reports the `.doubleColumn` it
  started with and shows it. Ignoring that report left the binding at `.all`
  while the screen showed two columns, since an unchanged value is never
  pushed again; `StatusColumnVisibility` takes the report and applies the
  shape in the next update, only when the first write is the columns it
  started with, so a first tap on an iOS that sends no report stands. A timestamped log the app wrote to the
  scratchpad (the simulator writes host paths) found the order (W2816). `NavigationSplitViewVisibility.automatic == .detailOnly`
  is true, since its equality compares the kind, so never test a rule on
  `.automatic` against `.detailOnly` as two cases (W2816).
- A `Button` whose label is only text merges the text into the button, so
  the text's `accessibilityIdentifier` is lost and the audit reports the
  whole button under the button's identifier; wrapping the text in an
  `HStack` with a `Spacer` did not change that. The tab and Settings rows,
  whose labels hold a `Label` or an avatar beside the text, kept their
  title's identifier. So the iPad's board rows failed contrast as
  `sidebar-board`, which `isOnSidebarRow` now names. Read the `AUDIT-ISSUE`
  line's `id` and `type` (9 is a button) before writing a filter (W2816).
- On iOS 27.2 the iPhone Duo's outer display (466 by 678 points, compact)
  draws the `TabView` as a column of icon-only buttons down the right edge, at
  about x 394 to 442, beside the status bar, which is on the right too. There
  is no `tabBars` element, so `app.tabBars.buttons` finds nothing and every
  test that opened a tab failed with "no Agents tab". Each button's identifier
  is its SF Symbol, its label the tab's name, with the badge in its value.
  `tabControl` falls back, where there is no tab bar, to the button whose
  identifier is one of the tabs' symbols and whose label starts with the
  name: the label alone also matches the Now filter's "Reviews" and the Boards
  column chips (W2972).
- Unfolding the Duo, like turning an iPad in a narrow window, swaps the tab bar
  for the sidebar, and SwiftUI builds every screen under the switch again, so
  a model made in a view's `@State` starts afresh. The review screen lost a
  Request changes draft and the file screen went back to the file it opened
  on. The router now keeps those models in `ScreenModels` by tab and route
  while the route is on its tab's stack, and `paths`' `didSet` drops the rest
  (W2972).
- The iPad review workspace (W2817) puts the spec beside the file when the
  detail is at least `ReviewWorkspaceLayout.sideBySideWidth` wide. It was 600
  at first, chosen against the 11-inch screen; lying down, the iPad (A16)
  shows the sidebar, the 300-point queue and the detail, and the detail
  measured 599 points, so the UI test found the spec above the file. The
  threshold is now 560. Measure the column the view lays out in (the UI test's
  frames give it) before picking a threshold. The workspace also changed the
  old review tests on the iPad: `ReviewUITests.testFitsTheLargestText` found
  the stacked buttons pinned under the header, so at the accessibility sizes
  they now follow the spec (`ReviewBarPlacement.followsSpec`), as the phone's
  follow the files (W2817).

## The Review tab's columns after a turn (W2817)

The review workspace made the iPad's Review tab a three-column split view, like Agents, so upright its sidebar folds behind the queue's button. `FoldUITests.testARequestChangesDraftSurvivesAFold` waited for a `sidebar-tab` row after turning the iPad back upright on the Review tab and failed "the shell did not show the sidebar", though the shell was regular again. Its wait now counts `review-workspace-spec`, which only the regular shell shows, as the sidebar. An iPad upright shows a file beside the spec, with no file screen and no Next file button to page, so `testAFileKeepsItsPageThroughAFold` opens the file on its side on an iPad, where `-StrideStubNarrowLyingDown` lays it out compact, then turns it upright, where the file screen sits over the workspace and hides its spec; with no tab bar in the window, the wait for the regular shell takes that as the sidebar.

Lying down, with the sidebar, the queue and the workspace side by side on the iPad (A16), the audit failed "Dynamic Type font sizes are partially unsupported" on a queue row's `card-identifier` ("W121", y 590) and on the sidebar Settings row's avatar ("AE", y 634.75): its larger text pushes the last rows out of their lazy lists. `ReviewWorkspaceUITests` ignores them with `isOnLazyCard` and `isOnSidebarSettingsPushedOut` (iPad, Dynamic Type, inside `sidebar-settings` only). Since the sidebar's rows stack at the accessibility sizes (D491), the audit pushes the Settings row out upright too, so every audit at the default text that shows the iPad sidebar passes `isOnSidebarSettingsPushedOut`: `ShellUITests`' each-tab and sidebar tests, `NowUITests`, `BoardsUITests` and `PromoteUITests` (W2974 review). The largest-text German tests audit it without the filter. `TaskUITests` and `GoalUITests` show the sidebar beside their pushed screens too and lacked the filter: W2819's iPad pass failed four and three of their default-text tests on the row's "AE", so their private `ignoringKnownIssues` now passes it, and their largest-text German tests audit without it. The same day `TargetUITests`, `AgentsUITests`, `GoalsUITests` and `StatusColumnsUITests`, which show the same sidebar beside the Agents tab's screens, passed every audit on the iPad without the filter. The judgement comes and goes, though: a later iPad run that day failed `StatusColumnsUITests.testAGoalOpensBesideTheList` on the row (the element's screenshot was the Settings row with its "AE"), so that suite's two default-text audits now pass the filter, and the other three still do not: add it to a suite when an iPad run fails on the row, the first time it does.

Once the sidebar rows stacked their icon above their title at the accessibility sizes (D491, W2974), the iPad pass of `ShellUITests` with `--audits` failed the same Dynamic Type issue on the Settings row upright, in `testEachTabOpensWithVoiceOverLabels` and `testSidebarListsTheBoardsAndSettings`: the taller rows push it out of the lazy list too. The filter, renamed from `isOnSidebarSettingsLyingDown`, now applies on an iPad in either orientation; those two tests pass it beside `isOnLazyCard`, and the largest-text German test, with no larger text to push the row out, audits it without the filter (a first draft put it inside `ignoringSidebarContrast`, which the German test also uses, and the reviewer caught it). The same run failed `testTabsFitTheLargestTextInGerman` with "no Agenten tab": upright at the largest German text the lazy sidebar had not made the fourth row. `tabControl` now drags the iPad sidebar's own column slowly until the row exists and can be hit (`app.scrollSidebar(toward:)`, which `SettingsUITests.sidebarSettingsRow` calls too): first toward where the row must be (below the window's middle when the list has made it, toward the start when the list has made the Settings row without it, toward the end otherwise), then back, eight drags each way.

## The tab bar on an iPad in a compact window (W2817)

`DiffUITests` opens the file screen on an iPad lying down with
`-StrideStubNarrowLyingDown`, which lays the shell out in a compact width, so
the iPad shows the tab bar and no sidebar. `StubSignIn.tabControl` returned the
`sidebar-tab` row for every iPad, found none and failed with "no Review tab". It
now returns the sidebar row when one exists, else the tab bar's button when a
tab bar exists, and only then the sidebar row on an iPad, so the failure still
names the sidebar.

A phone turned on its side with `-StrideStubWideLyingDown` shows the Review tab's queue and the workspace too. `ReviewWorkspaceUITests.testALargeChangeThisDeviceMayNotApproveShowsTheNotice` first opened the review through `openFirstReview`, which taps the first queue row as soon as it exists: on the iPhone 18 Pro the tap picked nothing and the detail still asked for a pick 15 seconds later. Waiting for `review-workspace-pick` before the tap, as the iPad's test does, changed nothing: the tap, at a point inside the row, still picked nothing. The test now runs on the iPad only, with `-StrideStubLargeReview`, and the phone's case is a follow-up: check a queue tap on an iPhone Duo's inner display, whose regular width is real rather than the stub's (W2817).

## The iPhone Duo's inner display: sidebar rows and the spec's files (D490, D491, W2974)

The W2974 walk of the inner display (951 points, the sidebar about 235 points
and the Review tab's queue beside the workspace) at the largest German text
found two mid-word breaks the audit passed.

- The sidebar's titles beside their icons broke ("Jetzt", "Boards"). At the
  accessibility sizes the row now puts its icon or avatar above the title
  through `SidebarLabelStyle(stacks:)` and the count pill under it, so the
  title has the row's whole width; the drawn selection, the pill and the
  VoiceOver reading stay as they were. `SnapshotTests.sidebarRowStacks`
  draws it.
- The spec's file rows broke the flag pill ("flagge d") and the path. The
  first idea, a wider side-by-side threshold, could not work: the iPad (A16)
  lying down leaves the detail 599 points (spec 228) and the Duo about 666
  (spec 256), so the iPad, which looked right, is the narrower of the two.
  The rows instead take the measured `tilesInOneColumn` signal the verdict
  tiles already use: `ReviewFilesSection(stacksRows:)` gives each
  `ReviewFileRowView` `stacks: true`, which puts the path on its own line,
  and the pill and counts are `fixedSize` so they never break.
  `SnapshotTests.narrowFileRowStacks` and `ReviewWorkspaceUITests`' iPad
  test (the flagged row taller than 60 points) prove it.
