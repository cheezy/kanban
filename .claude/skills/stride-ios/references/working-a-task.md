# Stride iOS: working a task

What W2796's four review rounds taught about doing a task in one pass, kept as written.

## Working a task without extra rounds

W2796 (the review screen) needed four review rounds and ran hours past its
claim. Each round found something a first pass could have found. Do these
before the first review:

- **Map the artboard before coding.** List every visible element of the
  artboard and its states (counts, identifiers, times, colours, empty and error
  states) and give each a field in a content type the view only reads, as
  `ReviewContent` does. Round 1 found four design elements missing and the
  section logic in the views.
- **Dispatch the planner on a medium task**, as the decision matrix says.
  W2796 planned inline and missed what the planner would have listed.
- **Write the largest-text UI test first**, launched with
  `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`,
  before any audit filter. A filter written first hid a bar that covered half
  the screen until round 2.
- **Keep each audit filter to one container**, named by an identifier, with
  its measured pair in a comment. A broad one is a review finding.
- **Follow the leaner test plan** (the user chose it on 2026-11-28, after
  W2803 took hours): while working, run only the changed suites on the iOS 27.2
  iPhone 18 Pro; before completing, one pass on the iOS 27.2 iPad of only the
  changed UI suites whose screens differ on an iPad. No task runs the whole
  scheme, and the hook checks no record of one (the user, 2026-12-03): the
  nightly CI suite and one run before a TestFlight build cover the rest. Since
  W3012 these runs leave the audits and the app's
  animations off; a change to visible UI runs its changed UI suites once with
  `--audits`, and the nightly full suite and the pre-TestFlight sweep audit
  everything. Dispatch the `stride-ios-reviewer` rounds before the first
  simulator run, so their fixes ride on runs you make anyway. Leave iOS 26 to CI rather than chasing the 26.4 audit's
  misjudgements locally: CI's pull request gate runs no audit, and a failure
  only in its nightly `full` suite becomes its own small task. Break-its cover the unit tests a task adds or changes, in one
  batch; skip UI-test break-its. Put no side project inside a task.
- **Check each `behaviour_test_matrix` row against its test**: the named test
  must assert that behaviour itself. Round 3 found a test named for the
  section order that did not check it.
- **Read every new doc comment against the code** it describes; round 3 found
  one that said a row stacks "when it does not fit" while the code stacks at
  the accessibility sizes.
- **Record the break-it list in full** in the completion notes, one break per
  line with the test and `file:line` that caught it, before the first review.
- **Run credo on any Elixir you touch** right away (see Strings in `stride-ios-design`).
- **Plan for the claim's hour.** A medium screen with UI tests on four
  simulators takes longer; the completion still counts after the claim
  expires, but say so in the notes.
- **A measured width must not feed back (W2817).** The iPad review
  workspace read its column's width with `onGeometryChange` on a
  `.frame(maxWidth: .infinity)` and picked side by side or stacked from it,
  with the spec's width a share of it. A frame without a minimum takes the
  child's width when the child is wider, so the side-by-side header widened
  the frame, the spec widened with the new width, and SwiftUI laid out
  forever: the UI test's tap on a review never saw the app idle, and every
  query then timed out. `sample` on the simulator's app process
  (`pgrep -x Stride`) showed `ReviewWorkspaceView.body` and `FlowLayout`
  being laid out again and again. With `minWidth: 0` the frame is always
  the column's width.


## W2818: keyboard shortcuts

The review shortcuts (J, K, F, A, R) are a `CommandMenu` in `ReviewCommands`,
which reads `ReviewShortcuts` through `@FocusedValue`. The shown review screen
sets it with `.focusedSceneValue`, so the menu acts on that screen and greys
out a shortcut that cannot act. Every shortcut is off while Request changes or
a sheet over the app is open, so "j" typed in the note stays in the note. A
goes through the view's own `approve()`, so it asks for Face ID as the button
does. J and K replace the shown review on its tab's stack through
`AppRouter.moveReview`, and stop at the queue's ends.

`ReviewQueueKeys.unqueued` was first a `static let` of a struct that holds a
closure. Swift 6 refused it (`#MutableGlobalVariable`), and the first
changed-suite run spent its build on the error. It is a computed
`static var` now.

## A focused value that never settled (W2818)

The review screens hand the ⌘ menu their shortcuts through
`.focusedSceneValue(\.reviewShortcuts, shortcuts)`. `ReviewShortcuts` holds a
`perform` closure, and the screen built a new one on every pass of its body.
SwiftUI compares a non-`Equatable` value by its bytes, so the closure's new
context made every value differ from the last: each pass changed the focused
value, the change drew the screen again, and the main thread never went idle.
The phone's R test waited 290 seconds for `review-title` and failed with
"Timed out while evaluating UI query". `sample` on the running app showed the
main thread inside `ReviewView.body` again and again under
`_UIHostingView.layoutSubviews`. Making `ReviewShortcuts` and
`ReviewQueueKeys` `Equatable` on what they show (which keys are on, the
neighbours, the sheet and cover flags), ignoring their closures, stopped it.
A unit test (`ReviewCommandsTests.equalByState`) pins the equality.

## A shortcut missing on a pushed screen (W2818 review)

F showed the next file only in the iPad's workspace, where the file sits
beside the spec. On a phone the review lists its files as rows and pushes
the file screen (`DiffView`) over the review; the covered review hands the
menu nil, and the file screen set no focused value, so F did nothing on
any iPhone with a hardware keyboard. The task reviewer caught it, not the
tests, which only asserted that F on the phone's review screen does
nothing. The file screen now hands the menu its own `ReviewShortcuts`
(`DiffModel.shortcuts(keys:)`, F on, J, K, A and R off), nil while the
router says the file is covered (`AppRouter.reviewFileKeys(for:on:)`), and
`KeyboardShortcutUITests.testFShowsTheNextFileOnTheFileScreen` presses F there, on a phone and on an iPad laid out compact. When
a shortcut acts on something more than one screen shows, list each screen
and give each its focused value and a test.
