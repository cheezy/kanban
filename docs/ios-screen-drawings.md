# iOS Screen Drawings

`ScreenSnapshotTests` draws every screen of the iOS app in every state, in
both themes, at the default and the largest text size, and on an iPhone and
an iPad. It is the app's snapshot suite (design sections 6.14 and 19.2 of
[NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)).
The suite and its cases are in `mobile/ios/StrideTests/Snapshots/`.

## No stored images

The suite keeps no reference image. A stored image differs with each
simulator, iOS version and font renderer, so it fails for reasons that are
not defects and has to be recorded again on every upgrade. Instead each
drawing is held to what must be true of it, in pixels:

- The window's corner is the screen's background token in that appearance.
- The text is drawn in the appearance's ink: dark on light, light on dark.
- Less than about a third of the screen is a surface of the other
  appearance, which catches a hard-coded white or black panel.
- Light and dark end within 12 rows of each other, so the theme did not
  change the layout or the content. When they end further apart, the longer
  drawing is measured above any shadow fading out at its end, such as the
  glass tab bar's shadow on iOS 26 in light (W3041).
- The largest text draws differently from the default text, and reaches
  more rows in a tall drawing, which shows a scrolled screen whole. A
  drawing the height of a phone or of an iPad's window is full either way.
- Every state of a screen draws differently from its other states, so
  loading, empty, nothing saved and gone each show their own view.

A failed assertion is the mismatch: there is no image to approve or record.

## The cases

Each screen and state is a `ScreenCase`: a name, the background token, and a
closure that builds the view with its model already in the state, against the
shared fixtures in `mobile/shared/fixtures/`. The cases never use real data
and never draw a token, an approval key or a signature.

Each case loads its model before it builds the view, so the view draws its
state at once. Nothing suspends between a screen's drawings, so the view's
own `.task` runs only after them and cannot change one. The fixture server
still answers the same however often it is asked. A loading state uses a
server that holds its requests (`ScreenFixtures.held()`), or holds only the
ones a part of the screen waits on (`ScreenFixtures.holding`). The suite
checks the model's state before the first drawing, and again after the last
for a change drawing itself makes, as an `onAppear` can, and fails a case
whose state moved.

`ScreenCase.all` lists every case a phone draws. A case can also ask for:

- `pad`: the iPad test draws it in a regular width, upright in light and on
  its side in dark, and checks its layout in both. `.column(640)` means the
  content keeps to a centred readable column, `.fills` that it spreads
  wider, and `.sidebar` that the shell draws its sidebar layout, which
  differs from what a compact width of the same size draws. `.sheet` is a
  sheet drawn across the whole window, where an iPad shows it in a narrower
  form sheet, so its drawings prove its theme and no layout.
- `inGerman`: the German test draws it at the largest text and checks that
  it differs from English.

The Boards "board" case draws the Backlog with goal G88's card above its two
tasks, and the "no goals" case the same page naming no goal, as when the goal
is archived, so its tasks stand alone (W3033). The "goal picked" case draws
that Backlog with G88 picked, its card's and its tasks' checks picked and the
bar counting it once (W3034). `SnapshotTests` draws the goal
card alone with a long German title at the largest text.

The review workspace and the task sheet exist only on an iPad
(`ScreenCase.padOnly`), so every test draws them in a regular width, in the
window of an iPad lying down unless the test names another. At the largest
text the workspace draws its one-column layout.

## What it leaves out

The suite draws most of the states a screen loads into, and these have no
case:

- A state only an action reaches, on any screen: the notice after a Now
  card's action, after a New task or a Settings save and after a promotion
  on Boards; a reply or a request for changes that failed; the notifications
  prompt after a failed save; and a review just approved or sent back, with
  its toast, or one whose decision the plan refuses. The UI tests reach the
  review's, and `SnapshotTests` draws the plan notice on its own.
- A saved copy shown offline, with the offline banner over it, on every
  screen but Now, Review and Boards, and Settings offline with its settings
  read.
- A review on its way again after the connection came back, which draws as
  the offline copy does until the answer shows
  (`ReviewModelTests`, "Approve is off between reconnecting and the fresh answer").
- The review workspace offline with nothing saved or unavailable, and the
  states of its file pane other than a loaded file. The phone's Review and
  Diff cases draw those states.
- The iPad's task sheet in any state but a loaded task. The phone's Task
  cases draw its loading, nothing saved, gone, archived, bare and already
  decided states.
- The blank screen the app shows while it starts and while it checks the
  sign-in, which `SnapshotTests` draws, and the Sign in screen's messages
  for a device with no passcode and for a failed sign-in. Its network
  message has a case.
- A board's other columns, which draw as its first one does, and a target
  for a read-only viewer, which draws as its owner's does.

## The tests

| Test | What it draws |
|---|---|
| `each screen in light and dark at default and largest text` | Every case, four drawings each |
| `each screen on iPad` | Every case with a `pad` layout, in a regular width |
| `each screen's states draw differently` | Every state of each screen with more than one |
| `each screen in German at the largest text` | Every case marked `inGerman` |

## Adding a screen or a state

1. Add a `ScreenCase` to the file of its feature in
   `mobile/ios/StrideTests/Snapshots/`, with a `holds` check on the model's
   state.
2. Add a new list to `ScreenCase.all`.
3. Run the suite on a simulator from the repository root:

   ```bash
   MIX_ENV=test mix ios.test --simulator <UDID> StrideTests/ScreenSnapshotTests
   ```

## In CI

[ios.yml](../.github/workflows/ios.yml) runs the suite with the other two
drawing suites, `SnapshotTests` and `SharedViewSnapshotTests`, in its
Snapshot tests step, in each device's first job, so it runs on the iPhone and
the iPad simulator. Its Swift Testing step skips all three. A test in
`test/kanban/app_workflows_test.exs` fails when a drawing suite is missing
from either step, named there only in a comment, or renamed on disk, and when
either step selects anything else. It takes a drawing suite to be one named
`...SnapshotTests`, so name a new one that way and add it to both steps and to
the test's `@drawing_suites`. [iOS CI](ios-ci.md) describes the workflow.
