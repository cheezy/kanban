# Stride iOS testing: break-it checks

How to run deliberate breaks in a scratch copy, script them, read their results, and the test gaps earlier break-its found.

## Break-it checks

- Run deliberate breaks in a scratch copy of `mobile/` in the session scratchpad,
  with its own `xcodegen` and `xcodebuild test` and its own simulator, so the
  real tree stays readable for reviewers. Restore Elixir breaks byte for byte.
- A scratch copy keeps its derived data, and an incremental build never removes
  a deleted `.lproj`: after a break that renames a locale, `LocalizationTests`
  fails on every later break. Clean that copy's build or ignore that test there.
- Write the break-it list before the review, one break per test, and run them in
  one script (W2789's `bi89.py` pattern: a fresh copy per break, `-only-testing`
  on the changed suites, a baseline run first and a restored run last). In W2789
  it found a test whose sample never reached the clamp it claimed to check, and a
  parameterized test that only round-tripped its own raw values.
- Have the break script print the `: error:` lines when its baseline fails: in
  W2789 an `#expect(widths.reduce(0, +) + 3 * 4 == 312)` on `[CGFloat]` did not
  compile, and the last 4000 characters of the log hid why. Give such a sum a
  typed `let` first.
- A broken `AsyncStream` that never ends makes a run take minutes; use a time
  limit trait on such tests.
- Stop when the baseline does not pass: a test that fails or crashes on the
  real code also fails under its break, so the break reads as caught. W2809's
  baseline exited 65 on a test that crashed the host, and its web-order break
  looked caught until the test was fixed and the break run again.
- To run one Swift Testing test, `-only-testing:` (and `mix ios.test`) needs
  the function name with its parentheses, `StrideTests/ApproveFlowTests/requestBodies()`
  (quoted in bash). Without them xcodebuild runs "0 tests in 1 suite" and
  reports TEST SUCCEEDED, so a break looks missed; treat a 0-test run as a
  broken filter, never as a pass. XCTest names take no parentheses, and their
  failures print as `File.swift:69: error: -[...]` with no column, so grep for
  `Test Case .* failed` too (W2799).
- Script the breaks: one entry per test with the file, the exact text, its
  replacement and the test's name copied from its `@Test("...")`, checked to
  occur once before any build. Record every test that failed, not only a match:
  in W2797 two breaks read as missed because the expected name was a guess,
  while the right tests had failed. Run each break with `-only-testing:` on its
  own suite, so a build costs seconds, and end with a run of every touched suite
  restored (W2797).
- Read a failed test's name from the log as the whole quoted string after
  `Test "`; cutting it at a word such as " with" also cuts "without" and turns a
  caught break into a false miss (W2792). Pick breaks that fail fast, such as
  yielding the wrong event, over ones that make a test wait for its time limit. A test stopped by its time limit logs `recorded an
  issue ... Time limit was exceeded` and may never print a `failed` line before
  the run ends, so a break-it parser must count that line as caught (W2791).
- A break that fails the build proves nothing about the test. A catalog the
  code reaches through generated symbols (`.widgetWaitingTitle`,
  `Color(.ink)`, `Image(.strideLogoTile)`) cannot leave a target without a
  compile error, so break a value inside it instead, such as one locale's
  text, and keep the build's guard for the rest (W2815).
- A drawing check on a whole face misses one part in the wrong ink: with the
  widget's count black in dark mode, its light title still passed "lightest
  above 200". Draw the part alone in both appearances, as `widgetAppearance`
  draws `DecisionsWidgetCount` (W2815).
- A routing test needs a fixture where only the condition it names differs:
  W2809's "needs_review false opens the read-only task" used a task that was
  also not reviewable, so dropping the `needsReview` check survived until the
  test marked the task reviewable.
- A race test that holds every request deadlocks under a break that sends
  twice: the second send waits on the same gate the test opens only after
  it, so the run ends at the time limit, and a break-it filter that drops
  "recorded an issue" lines shows no failed test at all. Hold only the first
  request (a one-shot flag), so a second send fails fast, and have the
  script print a time-limit line of its own (W2811's `sameTokenInFlight`).
- Every test a task adds or changes needs its own break-it record, including a
  test changed by a review fix and a new pair in `SharedViewAccessibilityTests`;
  W2801's round-2 review sent back seven tests that had none. A status ink is
  tighter on its soft fill than on `surface` in both themes, so a token break
  that fails a new ink-on-surface pair also fails the ink-on-soft pair: say so
  in the record rather than claim the new pair alone caught it (W2801).
- A model with several guards on one answer (a session, a request counter,
  the board and column shown) needs a race test per guard, each one where the
  others still pass: W2803's older-answer test raced two columns, so the
  column guard caught it and removing the request counter survived; so did
  removing forget's session bump, since forget also moves the counters and
  only an in-flight Show more depends on the session. A same-column race and
  a Show more held across a sign-out now cover them.
- Fewer guards need fewer race tests. W2810's `GoalsModel` has no session
  counter: `forget()` takes a fresh request number and marks every filter as
  showing it, so that one guard drops an answer or a Show more page from
  before a sign-out, and each guard left has a race test where only it fails.
  The review still found no test holding a Show more across a sign-out
  (`pageAfterSignOutDropped`, added in W2810): list each guard's races
  (reload, other filter, sign-out) for `load` and `loadMore` both.
- A changed assertion needs a break-it like a new one. When no plausible
  break can fail it, because the state it checks is already the default (an
  empty roster on a fresh model), give the test a state that can fail it
  first: W2810's `AgentsModelTests.empty()` now loads a full roster before the
  empty one, so keeping stale goals fails it.
- A test that calls the code it claims to test (`router.push(row.route)`,
  then checks `router.paths`) only restates itself. Assert what the model
  hands the view (`row.route`) and leave the tap to a UI test (W2810).
- `FixtureAPI(answeringPath:)` runs after `hold:` and the offline check, so a
  test that records the asks there counts only the answered ones, keyed by the
  path's query items (`GoalsModelTests.key(of:)`, W2810).
- A screen's list inside the tab's scroll view, such as the Goals list, is an
  eager `VStack`, as the other status lists are: in a `LazyVStack` the audit's
  larger text pushed the third row off the screen, the list let go of it, and
  the audit failed its mono identifier and fraction as "Dynamic Type font
  sizes are partially unsupported" (W2810). Only the Now, Review and Boards
  card lists stay lazy, with the `isOnLazyCard` filter.
- A UI test that a stacked Settings row is the switch first checked only the
  switch's identifier, its label and that a tap turned it. With the row's
  `.accessibilityRepresentation` removed, the identifier on the stack passed
  to the drawn `Toggle`, whose label is the same text, and the break passed.
  What tells the two apart is the frame: the row's switch is about 450 points
  tall at the largest German text, the drawn one 31, so
  `testASwitchRowIsTheSwitchAtTheLargestText` asserts a height over 100. The
  same row was hittable while its switch was below the screen, so the test
  drags until the window holds the whole row before tapping the switch at its
  foot (W2972).

## A guard no test can fail (W2972)

`Hyphenation.marked` returned early when
`CFStringIsHyphenationAvailableForLocale` said a locale had no rules. With
that check removed, `leavesJapaneseAlone` still passed: for Japanese,
`CFStringGetHyphenationLocationBeforeIndex` finds no point, so the text came
back unmarked anyway. The check was a shortcut with no behaviour of its own,
so it was removed and the test kept for the behaviour; the break list then
had one break per remaining guard, each caught.

## A race guard that holds only with the animations on (D492)

`FoldUITests.testChangesSentThroughAFoldLandOnce` guards D492: changes for
a review land while the upright turn builds the shell again, and the Request
changes sheet must close. W2974 broke it with the sheet presented by the
review screen again and saw it stay open once in four runs. Since W3012 a
plain `mix ios.test` run, the one a task makes, launches the app with
`-StrideStubNoAnimations`. Run that way, the same break in a scratch copy
passed eight iterations in eight (`-test-iterations 8`, iPhone 18 Pro), so
the guard caught nothing in the runs a task makes. With the runner given
`TEST_RUNNER_STRIDE_AUDITS=1`, which keeps the animations, the break failed
eight in eight at the sheet-gone assertion and the restored code passed
eight in eight. The test now launches through
`launchSignedIn(keepingAnimations: true)`, so it runs with the animations in
every run. Break a UI race guard both ways; a guard that fails only with the
animations on keeps them.

## A guard a retry repairs, and a guard already enforced (D496)

Six of D496's 24 break-its passed in the first batch (breaks 18 to 21, 23 and
24 in its log; count them from the log's `failed=[]` lines, never from
memory). Each had a different cause, only one guard was redundant, and one
break could never fail.

- `showList`'s filter keeps a board a column's 404 took away out of a saved
  list (`fresh && request > $0`). Broken, the saved list a failed list shows
  put Mobile back, `load()` chose it again, its column answered 404 again and
  `vanish` took it away before the test looked. The behaviour the guard
  saves is one ask, so `laterFailedListKeepsBoardGone` counts Mobile's column
  asks and expects one.
- Pruning `goneBoards` only at a fresh list was redundant: a saved list shown
  at request r drops only entries numbered at most r, which matter only to
  lists numbered at most r, and `loadList` refuses those
  (`request > shownListRequest`). The prune is now unconditional, with no
  test of its own.
- `forget()` clearing `goneBoards` passed because `choose(.ready)` sends a
  list beside the column, and that list, landing after the 404, pruned the
  entry before the sign-out. `forgetDropsGoneBoards` now marks the board gone
  through `select` and `loadColumn()` alone.
- `vanish` leaving a selection the person moved had no test where the person
  moved it while the 404 waited on the cache (`vanishLeavesLaterChoice`,
  holding the cache with `HeldCacheClock`).
- A 404 before any list shows asking for a column a list or the person had
  already asked for passed because the code it broke went away: `vanish` now
  stops at `guard hasAnswer else { return }` before any list shows, and the
  list that comes chooses the board and asks for its column. B2.8 breaks that
  path, and `BoardsModelTests.swift:850` catches it.
- A 404 saving the list before it asks for the next column (B2.10) could
  never fail: both orders are correct, since the save and the next column's
  request start together through `async let`, and nothing a test can see
  depends on which goes first. Record such a break as not catchable by
  design, with the reason, rather than writing a test that pins an order.

## Records written out in full (D496)

D496's first break records cut each list of failed tests at three names and
ended it in "(+N more)", to keep the lines short. The task reviewer then asked
for breaks that failed `chipCounts` and `offlineSavedCounts`, which two of
those records had caught all along, in their cut-off part. A record is the
evidence the reviewer reads: write every failed test with its `file:line`, and
rebuild the lines from the batch logs (`Test "<name>" failed`) rather than
from memory.

## A guard reached only through more than one page (W3034)

After a refused promote the Boards model reloads the column and lets go of a
picked goal the column no longer holds. Two guards do it: `showColumn` drops a
goal with no card on a whole column (only when no further page waits), and
`reloadPicked` pages on while a pick is not shown, then keeps only what the
pages held (`keep(only:goals:)`, behind `allPicksShown`'s goal check). The
breaks of the second pair passed every test at first: each test's reload
answered one page, so `showColumn` had already dropped the goal and the guard
under test had nothing left to do. `archivedGoalDroppedAfterPaging` gives the
reload a first page that lacks the goal and says a second page waits, and a
last page that still lacks it, so only the paging guards can drop it; both
breaks then failed it. The task review also found that a refusal test whose
only break emptied a goal-only selection failed before the promote was sent,
so it never showed the test catches its own path: break the path itself (the
refusal keeping the picks, the generation check, the reload after a promote)
and record that break for the test.
