# Stride iOS versions: contrast audits

The contrast audit's misjudgements on iOS 26 and 27, on the iPad and the iPhone 18 Pro, and the filters for pinned bars and sheets.

## Versions

- The iPhone 18 Pro (iOS 27.2) audits differently from the iPhone 17 on
  the same 402-by-874 screen: it failed `ReviewUITests` on main (a section
  heading just above the review's bar reported clipped, and text just above
  the Approved toast's shadow reported low contrast) while the iPhone 17
  passed. Run a task's UI tests on the 18 Pro too, and when one fails there,
  run main's copy on it before blaming the change (W2801).
- The iPad 26.4's contrast audit judges a lone `Text("•")` list bullet from a
  tight crop and fails it in `ink-3` and in `ink-2` alike, though it is hidden
  from VoiceOver inside a combined element and the 27.2 runs pass it. Draw a
  decorative marker as a shape: `TaskTextList` lays a `@ScaledMetric` `Circle`
  over a hidden "•", which keeps the first line's baseline (W2802).
- iOS 26 and 27 report a contrast failure on plain text when a
  `performAccessibilityAudit` call also resizes text, because the screen is
  still scrolling; `app.auditAccessibility()` runs the contrast check alone
  first. On an iPad the contrast audit fails a lone mono digit from a tight
  crop although its pair passes: the attempt sheet's exit code "1" is `ink` on
  `surface`, and a Now filter count is `ink-3` (`ink-2` when selected) on
  `surface-sunken`. Read the failed test's "Element Screenshot" with `xcrun
  xcresulttool export attachments` to see which text it judged, then ignore
  only that element by an identifier on its container, as `isOnSegmentCount`
  and `isOnAttemptRowValue` do (W2794). The same goes for a semibold
  footnote status pill: the diff header's "flagged" pill (`st-blocked` on
  `st-blocked-soft`, about 7:1 in dark) failed in dark on the iOS 27.2 iPad
  and both iOS 26.4 simulators while the iOS 27.2 iPhone passed it, so a run
  on the iPhone alone, as `after_doing` does, misses it; `isOnFlaggedPill`
  ignores it by its identifier (W2797). The header's counts beside the pill
  went the same way: at xxxLarge in dark the iOS 27.2 iPad (A16) failed a
  crop of the lone "−1" (`st-blocked` on `bg`, 8:1) and passed the same
  header at the default text, while the iPhone 18 Pro and the iPhone Duo
  passed it at xxxLarge; `isOnDiffCountsOnIPad` ignores the counts on an
  iPad only, and `SharedViewAccessibilityTests` now holds `st-done` on `bg`
  beside `st-blocked` (2026-12-04, W2819). The review's file rows went
  the same way later that day: at the default text in light the iPad failed
  a crop of the lone "−4" in "+120 −4" (`st-blocked` on `surface`) in two
  `ReviewUITests` tests of one run, after passing the same rows in earlier
  runs. A row is one element with no child to name, so
  `isOnReviewFileCountOnIPad` tells the count by its place: inside a
  `review-file` or `review-file-flagged` row, in its trailing half, no wider
  than 80 points; it is part of `isKnownOnReviewScreenWithoutBar`, on an
  iPad only (W2819). The issue text says only "Contrast
  failed for SwiftUI.AccessibilityNode"; the element screenshot names it.
  Each failing audit here reported a single issue, so a new filter can
  uncover the next misjudged element: after adding one,
  rerun the whole suite on every simulator. In W2797 the pill's filter
  uncovered a diff line judged from its lone line number "1" on both iPads
  (`isOnDiffLineOnIPad`), and on iOS 26 the file screen's "Back to verdicts"
  and a review section's heading just above the tab bar at the largest
  text (`diff-bottom-bar` and `card-section-heading` in
  `isOnReviewContrastMisjudgedOnIOS26`). Export the attachments of a run
  you keep: `mix ios.test` reuses its derived data, and a later run removes
  the earlier result bundle. iOS 26 reports some SwiftUI `Link`s as buttons, so a UI test finds a
  link as a link or a button (commit 7975ed01).
- To audit a screen in both appearances, set `XCUIDevice.shared.appearance`
  and launch the app fresh for each, so the audit never reads a screen still
  changing colour. iOS 26.4's contrast audit failed the review's bar buttons
  (once from a crop of the Approve button's lower edge), its header avatar and
  its `ink-2` "Flagged first" on every run, from a fresh launch too, while iOS
  27.2 passed them and their pairs reach 4.5:1; `ReviewUITests` ignores those
  three containers on iOS 26 only (a `guard #available(iOS 26, *)` and a `guard #unavailable(iOS 27)`; Swift rejects both in one statement. Until W2797 it had only the second, which also let iOS 17 and 18 skip them). CI runs the
  XCUITests on iOS 26.5, so run the 26.4 simulators before completing (W2796).
- On the iOS 26.4 iPad, `ShellUITests.testEachTabOpensWithVoiceOverLabels`
  failed contrast on the Review queue's "3 waiting" on main as well, and
  `NowUITests.testRepliesToAReleasedTask` fails now
  and then on the keyboard's prediction bar ("TUIPredictionViewCell is missing
  useful accessibility information"), a system view (W2796).
- Switching `XCUIDevice.shared.appearance` and auditing straight away gave
  "Contrast nearly passed" on the navigation title, read mid-change. Launch
  the app fresh in each appearance instead, as the bullet on auditing both
  appearances says (W2796).
- `.accessibilityElement(children: .ignore)` gives VoiceOver one element, but
  XCUI and the audit still see the children: the audit failed a diff line's
  thin "−" marker (7.3:1 in dark) from a 7-by-16-point crop.
  `.accessibilityHidden(true)` on that child did not take it out of XCUI or the
  audit, as W2793 found for a sidebar count: search this skill before trying a
  fix it may already rule out. Merge such a glyph into a neighbouring text
  instead, as `DiffLineContent.gutter(in:)` puts the marker after the line
  number, so there is no element of its own to fail (W2797).
- Anything pinned above a bar covers the text scrolled behind it too: on a
  phone the review's problem notice failed contrast on the row behind it,
  while the iPad, with the content short of the notice, passed. Wrap such a
  notice in an `.accessibilityElement(children: .contain)` with an
  identifier and add it to `pinnedBars` (`review-problem-notice`,
  `review-approved-toast`, W2799), and excuse only text behind it
  (`frame.minY < bar.frame.maxY`), or the buttons below it go unaudited.
- A `.contain` container with an identifier around a single child that is
  itself a `.contain` element with an identifier takes over the child's
  identifier: wrapping the review's notice-or-toast stack hid
  `review-approved-toast` from XCUI whenever the toast showed alone. Name
  each notice on its own view instead (W2799).
- An audit filter that tells a pinned bar's own buttons apart by whether an
  element's middle lies inside the bar also lets through a heading half under
  the bar. Test membership instead: look for the element's label among the
  bar's descendants, as `isUnderBarsContrast` does (W2797).
- A row scrolled up past the navigation bar sits under the status bar, above
  the bar's frame rather than inside it, so a filter that only asks whether
  the bar's frame meets the element misses it: the Goal screen's first
  identifier, at y 36 over a bar from y 62, failed contrast on the iOS 27.2
  iPhone 18 Pro after a scroll to the end. `isUnderBarsContrast` now counts
  an element wholly above a navigation bar too (W2809).
- An iPad audit failure on a count inside a tile can name the count as its own
  node without the tile's identifier; match it by frame containment in the
  tile, as `isOnCriteriaTile` does (W2796).
- A filter that skips issues under a pinned bar also hides the bar's own
  faults. Pair it with a largest-text test that launches with
  `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`
  and audits while scrolling; it found the review bar taking half the screen
  and splitting "Approve" mid-word. At accessibility sizes put such a bar's
  buttons, stacked, at the end of the scrolled content (W2796).
- The contrast check measures pixels, so thin small text can fail on an iPad
  (2x) and pass on an iPhone (3x): the Now filter's 11-point mono count in
  `ink-3` on `surface-sunken` failed there though the tokens reach 5:1, and
  still failed in `ink-2` (about 9:1), because the audit judges it from a
  7-by-16-point crop. A darker ink does not fix that: ignore such an issue
  narrowly, by its frame and text, as `isOnSegmentCount` does, or by an
  accessibility identifier, as `isOnCardMonoText` does for the cards' "D21"
  identifiers, and run the UI tests on the iPad before calling an audit fix
  done (W2793).
- A text bar button on iOS 26 and 27's glass fails the contrast audit even in
  `ink`, black on white to the eye ("Contrast failed for
  SwiftUI.AccessibilityNode"), so a sheet's Close button sits in the sheet's
  content with its title, as `ShellSheetView` does (W2790). The audit's element
  screenshot is in the xcresult: `xcrun xcresulttool export attachments
  --path <xcresult> --output-path <dir> --test-id "<Suite>/<test>()"`.
- On an iPad a form sheet leaves the screen behind it dimmed and out of
  VoiceOver's reach, and the audit reports that text as "Potentially
  inaccessible text" (`.elementDetection`) with a nil element. `ShellUITests`
  ignores only that issue, only on an iPad (W2790).
- A screen the iPhone shows as a sheet is a form sheet on an iPad, shorter
  than the screen: the notifications prompt passed every iPhone audit, then on
  the iOS 27.2 iPad failed contrast on "Quiet hours" half behind its pinned
  answers (taller with the failed-save notice) and on the German title past
  the sheet's bottom edge at the largest text. Run a new sheet's UI tests on
  the iPad before review, name its scroll view's title in `sheetTitles` for
  `isPastSheetEdge`, give its pinned bar an identifier and a filter of its own
  rather than `isUnderBarsContrast`, whose tab-bar reach would skip the sheet's
  own buttons over an iPhone's tab bar, and audit contrast a third of the
  sheet at a time on the way down (`XCUIApplication.auditScrolling`, which
  Settings, Capture and Notify share since W2814), ignoring at
  each step text partly past the scroll view's edges
  (`isPartlyOutside(scrollViewTitled:)`): the iPhone's audit failed a sample
  card half past the prompt's top edge (W2811). The sheet itself clips that
  text at its edge: only the audit's crop of the element takes in the dimmed
  screen beyond. In a screenshot the Now screen's card title, lined up just
  under the sheet's edge, can look like the prompt's title spilling over.
  Crop the screenshot at full size before you call it an overflow, and add no
  `.clipShape` for it. The method is in stride-ios-testing, under "Prove
  clipping or overflow in pixels" (W2811).
- The iPhone Duo's outer display (466 by 678 points, iOS 27.2) has no tab
  bar along its bottom; the tabs are a column down its right edge. So the end
  of a scrolled screen runs to the bottom edge under the home indicator, where
  `isUnderBarsContrast`'s tab-bar reach never applied, and the audit failed
  text the edge cut: a Now card's Reply button in `ShellUITests`, the Goals
  list's "1 wartet auf Sie", the read-only task's "Older comments are on the
  web" and the offline Settings sheet's last switch, each with only its top
  few points on the screen. In the Request changes sheet at the largest German
  text it failed the review's "blockiert W102" pill behind the sheet, which a
  shorter screen leaves showing above the sheet, all but its last ten points
  above the top edge. `isCutByScreenEdge` in `AccessibilityAudit.swift`
  excuses a contrast issue on an element that reaches past the window's top
  or bottom edge, and `isUnderBarsContrast` now uses it for the top edge too;
  the sheet tests, whose filters were iPad-only, add it. Each such element is
  audited wholly on the screen once scrolled to, by the same test or another
  (W2972).
- The home indicator is drawn over a phone's bottom 34 points, where a tab
  bar usually covers the content. The offline Settings sheet's last switch
  line, "A target you own is at risk or missed its date", ended a point
  above the Duo's bottom edge with the indicator across "its date", and the
  audit failed its contrast. `isCutByScreenEdge` counts text that ends in
  that strip (`homeIndicatorReach`) as cut by the edge (W2972).
- The first version excused that strip on every phone, and through
  `isUnderBarsContrast` it reached Now, Shell, Review, Boards, Diff and the
  sheets on the iPhone 17 and 18 Pro, where a tab bar or a pinned bar covers
  the strip and text ending there deserves its audit. The
  `stride-ios-reviewer` agent flagged it as wider than its evidence. The
  strip now counts only in a window of the outer display's 466 by 678 points
  (`duoOuterDisplay`); a cut by the window's top or bottom edge still counts
  on every device, since half-drawn text is faded everywhere. Scope an excuse
  to the device the evidence came from (W2972).
- On the iPad the review workspace shows the Approved toast inline under the
  header rather than floating over the screen. Its shadow, `ink` at 0.18
  with a 12-point radius, is near white in dark mode, and it spread a light
  glow behind the review's details line above the toast; the audit failed
  that line's contrast ("Claude · 1 hr, 35 mins · G11 …", `id=-`, type 48).
  `DecisionToast` takes `floats`, and the workspace passes `false`, which
  draws no shadow. A floating toast keeps it (W2817).
- On the iPhone Duo's outer display (466 x 678 points) the Sign in screen's
  locked panel is taller than the window, and its "See the plans" link sat
  half below the bottom edge, inside the home indicator's strip. The audit
  failed its contrast ("Contrast failed for SwiftUI.AccessibilityNode"),
  judging a glyph cut by the edge. The excuse for the strip already covers
  text that ends in it; the link started above it, so the test now scrolls
  the link wholly into `scroll(_:intoAuditedPartOf:)`'s part and asserts
  that before the audit, rather than widening the excuse (W2974).
- The iPad (A16) 27.2's audit of the task sheet over the goal, at the largest
  German text in dark, failed "Contrast failed for SwiftUI.AccessibilityNode"
  twice. The element screenshot showed the goal's dimmed "FERTIG" column
  heading below the sheet, #545655 on #050806, about 2.6:1, and the first fix
  excused elements wholly outside the sheet (`isBehindTaskSheetOnIPad`). It
  failed again: the activity's `Find the "Each row shows the role" StaticText`
  query named the element, the task's second acceptance criterion, cut by the
  sheet's bottom edge at about y 920 of the 1180-point window, and its
  screenshot is the crop of the screen behind where the text would be. The
  task sheet's title and Close stand above `TaskDetailView`'s scroll view, so
  `isPastSheetEdge`, which finds a sheet's scroll view by `sheet-title`,
  never matched. `isKnownOnTaskSheet` now excuses, on an iPad only, text
  partly outside the scroll view that holds `task-name`, and the test steps
  down the sheet with `auditScrolling` so each part is audited wholly inside
  (W3029).
