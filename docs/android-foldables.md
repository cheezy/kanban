# Android Foldables

How the Android app looks and behaves on a foldable's two displays, what a fold
keeps, and how it was checked. The bar, the rail and the panes are chosen by
the window's width ([Android App Shell](android-app-shell.md#wide-windows)). A
hinge only sets which side each pane keeps to, and no layout depends on the
device's model.

## The two displays

| Display | Window | Layout |
|---|---|---|
| Outer, upright | under 600 dp wide | the phone's: the bottom bar, one screen at a time |
| Outer, on its side | 600 dp wide or more | the rail and the panes, as on any window that wide |
| Inner, either way | 600 dp wide or more | the rail and the panes: a 300 dp list beside its detail |
| Inner, half open on a table | as the inner display | the same panes, side by side |

The Stride Mobile design has no artboard drawn for a foldable. On 2026-12-22
the user had this built without one (W3038), so the outer display is held to
the phone artboards and the inner one to the tablet's: `AndroidTabletReview`
and the rail and panes the app already draws on a tablet.

## What a fold keeps

Android makes a new activity when the app moves to the other display. The app
keeps:

- the destination, the picked review, target, goal or task, and what is open
  over it;
- the file picked in the review workspace: the outer display shows that file
  over its review, and unfolding shows it in the workspace again. With no file
  picked, the outer display shows the review;
- the picked file behind an open Request changes sheet: cancelling the sheet
  on the outer display shows the review, and unfolding shows that file again;
- an open Request changes sheet with its notes, an open reply on Now with its
  draft, and the New task sheet with its text;
- an open Settings screen with an open time, zone or sign-out dialog.

A process Android ended while the app was folded brings back the picked file,
the Request changes sheet with its notes and the reply with its draft, on
whichever display the app opens. What is saved for that is ids, a file's
number and the text the person typed (`KeptFile` in `:feature:review`,
`KeptReply` in `:feature:now`); the review and the file are read again. An app
that comes back at Sign in forgets all of it (`ReviewSessions`,
`NowViewModel.forget`), so the next person finds nothing of the last one's.
Leaving the review forgets its picked file too, also when the app came back on
the outer display and never showed the file again.

A fold never widens what a screen shows: the review and its files hold
`FLAG_SECURE` on both displays, and a review that is gone is not kept.

## Found and fixed

The first check (W3038, 2026-12-22) went through every screen on both
displays, upright, on its side and half open. It found and fixed:

- folding with a file picked in the review workspace showed the review alone,
  and unfolding then started at the first file;
- folding with the Request changes sheet open lost the picked file behind it,
  and so did cancelling the sheet before unfolding;
- a process ended in the background lost the picked file, the open Request
  changes sheet and the open reply;
- the notes of Request changes stayed saved when the process ended and the app
  came back signed out, where the next person could have opened them;
- a goal's title in German at the largest text was squeezed beside its pill
  until its short words broke; the pill now goes under the title.

The check found no other difference from the phone's and the tablet's artboards
beyond the limits below.

## Accepted limits

- An attempt's sheet on Now, a Settings dialog and a board's menu close when
  Android ends the process.
- The Agents list starts at its top again after a process ended.
- At the largest text the Agents switch and a board's column chips scroll
  sideways in the 300 dp list, so the picked chip can be past the edge.
- "Too large to approve on a phone" follows the kind of device the app reported
  at sign-in (`ThisDevice.deviceClass`), which a fold does not change.
- The iOS app shows the review, not the picked file, after its window narrows.

## Tests

- `FoldableTest` in `:app` folds and unfolds a real foldable emulator and
  follows the bar, the rail, an open file, the Request changes sheet and its
  notes, with the accessibility checks on. On a phone or a tablet, CI's
  included, each of its tests ends without a verdict.
- A `…FoldableScreenshotTest` in `:app` and in each feature module draws its
  screens on both displays, in both themes, in English at 100% and in German
  at 200%.
- `AdaptiveLayoutTest` and `ProcessDeathTest` in `:app` change the window and
  end the process under the running app; `DiffChosenFileTest`,
  `NowSavedReplyTest`, `NowSheetRotationTest` and `ReviewHandoverTest` hold
  each kept part on its own, and `ReviewSessionsTest` that it goes at Sign in;
  `ListDetailPaneTest` and
  `ReviewWorkspaceScreenTest` hold the panes half open on a table.

To run `FoldableTest`, make a foldable AVD once, start it, and run the one
class from `mobile/android`:

```bash
avdmanager create avd -n Pixel_Fold_API_37 -d pixel_fold \
  -k 'system-images;android-37.0;google_apis_playstore;arm64-v8a'
emulator -avd Pixel_Fold_API_37 -no-snapshot-save
./gradlew :app:connectedDebugAndroidTest \
  -Pandroid.testInstrumentationRunnerArguments.class=com.stridelikeaboss.app.FoldableTest
```

`adb shell cmd device_state print-states` lists the device's postures and
`adb shell cmd device_state state <id>` sets one; `state reset` gives the hinge
back. A fold locks the emulator, so wake it with
`adb shell input keyevent KEYCODE_WAKEUP` and `adb shell wm dismiss-keyguard`.
