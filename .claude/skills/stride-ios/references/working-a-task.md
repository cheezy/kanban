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
  iPhone 18 Pro; before completing, one pass of them on the iOS 27.2 iPad; the
  hook then runs the iPhone, and its `mix ios.test` record line goes into the
  completion. Leave iOS 26 to CI rather than chasing the 26.4 audit's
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
