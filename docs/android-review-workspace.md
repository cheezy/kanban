# Android Review Workspace

This document is for contributors who work on the native Android app in
`mobile/android`. On a window of 600 dp and wider the Review destination
shows the queue with the picked review beside it: the review's spec next to
the open file's diff. The document describes how the workspace is put
together, how it lays out, what a decision does there, and how it shares its
pick with the phone's screens. It follows the AndroidTabletReview board of
the Stride Mobile 1.0 design artifact and the note on that board that says
how the iPad app was built.

## Built from the phone's view models

The workspace has no loading, approving or paging of its own.
`ReviewWorkspaceViewModel` in `:feature:review` combines the state of four
view models the phone's screens use too:

| View model | What it gives the workspace |
|---|---|
| `ReviewQueueViewModel` | the queue, and the sentence shown while nothing is picked |
| `ReviewViewModel` | the review, its notices and both decisions ([Android Review](android-review.md)) |
| `RequestChangesViewModel` | the Request changes sheet and its draft |
| `DiffViewModel` | the files, one page each ([Android Diff](android-diff.md)) |

Approve runs the same `ApproveFlow` with the same BiometricPrompt as on a
phone. Whether it is offered is the server's `approvable_here` alone: a large
change is approvable here when the server says so, and where it says no, the
large-change guard and Approve on tablet or web show as on the phone. The app
never works out or sends a `device_class`: neither the challenge nor the
approval has such a field, and the server takes it from the device's sign-in
([OAuth](api/oauth.md)).

## Layout

`ListDetailPane` in `:core:designsystem` places the queue and the workspace
with Material's `ListDetailPaneScaffold`: a 300 dp queue, or half the space
where two halves are narrower than that, and the workspace in the rest. The
queue stays in portrait too.

`ReviewWorkspaceUiState.layout` picks how the workspace lays out from its own
width and the font scale:

| Layout | When | What it does |
|---|---|---|
| Side by side | the workspace is 560 dp or wider | the header with both buttons at its end; the spec (0.85) beside the file (1.15), each with its own scroll |
| Stacked | narrower, as on a tablet held upright | one scroll: the header, both buttons, the spec, then the file |
| Stacked, buttons last | a font scale of 1.5 or more | the same scroll with the buttons after the spec, one above the other |

The spec has the summary, the acceptance criteria with a word for each status
(Met, Not met or Not assessed), the reviewer verdicts, the checks and the
files. The verdicts take one tile to a row beside the file, and in a stacked
spec narrower than 360 dp; a wider stacked spec has two.

The footer names the [keyboard shortcuts](#keyboard-shortcuts) and ends with
"Approve still asks for a fingerprint or face check". It stays in place under
the spec and the file side by side, and is the end of the scroll when stacked.
The line about Approve goes once the review is decided, here or by someone
else, and does not show where a large change can be approved only on another
device. It stays while Approve waits for a connection or for a resubmitted
review to reload.

The first file opens with the review. A row of the files list, a swipe across
the diff or F shows another one; there is no Next file or Back button, and
TalkBack has Next and Previous as actions of the file. The spec marks the
file on show by its path. A file the person showed this way is their pick, and
the phone's layout opens it over the review; the first file, which nobody
picked, does not.

## Keyboard shortcuts

| Key | What it does | Where |
|---|---|---|
| J, K | shows the next or the previous review of the queue | the workspace, the phone's review |
| F | shows the next file | the workspace, the phone's file screen |
| A | what a tap on Approve does, BiometricPrompt included | the workspace, the phone's review |
| R | opens Request changes | the workspace, the phone's review |

`ReviewShortcut` in `:feature:review` holds the keys, and
`Modifier.reviewShortcuts` runs them with `onPreviewKeyEvent` around the whole
screen. A key does only what could be tapped then: A is off offline, on a
large change this device may not approve and once the review is decided. J and
K stop at the ends of the queue, and wait while an approval is on its way.

The screen matches the key and never the letter it types, so the shortcuts
work in every input language. It leaves a key alone while a text field has the
focus, while the key is held down, and with Ctrl, Alt or Meta. All shortcuts
are off while a sheet or Settings is open: `ShellState.coversReview` in `:app`
covers the shell's own.

A key reaches only what holds the focus, so the screen takes the focus when
nothing inside it has it: at first, on another review, after a sheet closes,
and when the control that had it goes or is disabled, such as a notice's Close.
It leaves the focus alone when the person moves it to something else, such as
the navigation rail.

The header's buttons show their keys, which TalkBack does not read. The
system's list of keyboard shortcuts (Meta+/) has all five under Review, which
`MainActivity.onProvideKeyboardShortcuts` hands over from
`reviewShortcutGroup`.

## After a decision

A decided review stays picked with its toast under the header, whose Next
picks the next review of the queue. It stays when the queue no longer lists
it, or is empty. The decision forgets the cached review and its diffs, as on
the phone: the file on show and the pages already read stay on screen from
memory and are not fetched again (`DiffViewModel.settle`). A file not read
before the decision is still asked for, and says it is gone when the server no
longer has it.

Leaving a decided review for another destination ends the pick
(`ShellViewModel.endReview`), so coming back shows the queue with nothing
picked. Folding the device does not: the phone's screen shows the same
decided review and its toast. An undecided review stays picked.

## The pick

The pick is the review on the Review destination's stack
(`ShellState.pickedReview` in `:app`), the same one the phone opens over its
queue ([Android App Shell](android-app-shell.md#wide-windows)). So a fold, a
rotation or a resize keeps it, with an open Request changes draft and the
file picked. A process that ended keeps the task's id, the picked file's number
and the notes being typed, and none of the review's text; a decided review
picked before then says it no longer waits
([Android Foldables](android-foldables.md)).

Another pick replaces the review at once. What the last one left in a view
model never shows: `ReviewWorkspaceUiState.forPick` shows the skeleton until
the review of the new pick answers.

The workspace holds `FLAG_SECURE` while a review shows, as the review screen
does.

## Trying it

A debug build started with the stub sign-in's `large` mode has a large change
that may be approved first in its queue
([Android Sign-in](android-sign-in.md#the-stub-sign-in)).

## Tests

- `ReviewWorkspaceViewModelTest`: a pick's spec and first file, a large change
  approved, `approvable_here` false keeping Approve off, no kind of device in
  what an approval sends, and a decided review staying picked.
- `ReviewWorkspaceLayoutTest`: the layouts, the blocks and their order.
- `ReviewWorkspaceScreenTest` and `ReviewWorkspaceLocaleTest`: what shows, what
  a tap and a swipe send, and what TalkBack reads, in all seven locales.
- `ReviewWorkspaceScreenshotTest`: a picked, a decided, a too-large and an
  empty workspace, one being approved, its notices and problems, offline and
  what stands in for a review, in both themes, at 100% and 200%, on the tablet
  and at the narrowest width.
- `ReviewShortcutsStateTest`, `ReviewShortcutsTest` and
  `ReviewShortcutsRouteTest`: which keys are on in each state, what each one
  sends, and A through the view models with one prompt.
- `ListDetailPaneTest` (core:designsystem): the columns' widths and a hinge.
- `ReviewHandoverTest`: the phone's screens and the workspace passing a
  review to each other.
- `:app`: `ReviewPanesTest`, `AppShellPanesTest`, `AdaptiveLayoutTest` and
  `ProcessDeathTest` hold the pick through a fold, a rotation and a process
  that ended; `ReviewKeysTest` presses the keys in the running app, and
  `KeyboardShortcutsHelperTest` reads the system's list;
  `ReviewWorkspaceTest` approves a large change on a tablet emulator, and
  `KeyboardShortcutTest` sends the keys through Android's own input.
