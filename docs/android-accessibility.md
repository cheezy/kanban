# Android accessibility

How the Android app is held to TalkBack, large text and long languages: the
accessibility audit that opens every screen on the emulators, the local gate
that asks for it, the guards beside it, the exceptions with their reasons, and
the shared pieces that keep a new screen passing.

## The audit

`AccessibilityAuditTest` in `:app` walks through the app as the debug build's
stub sign-in fills it (`AuditWalk`), and on each screen, sheet, dialog and menu
that `AuditedScreen` names it runs the Accessibility Test Framework's checks
over every window, from the top of each list to its end. It also fails on a
text that is cut off and on a long German word that breaks with no hyphen.

Each walk runs in three settings (`AuditSettings`), which the test puts on the
device and takes off again:

| Setting | Language | Text | Display size | Theme |
|---|---|---|---|---|
| `ENGLISH_LIGHT` | English | 100% | default | light |
| `GERMAN_LARGEST` | German | 200% | the largest | dark |
| `JAPANESE_BOLD` | Japanese | 100%, Android's Bold text on | default | light |

A failed walk lists every finding with its screen, not only the first.

Animations are off in every emulator test, and the audit refuses to start with
them on: a control measured while it slides in has no size to check.
`StrideAndroid.kt` sets `animationsDisabled` for every module, and
`android_project_test.exs` holds it there.

## The gate

The audit is a local gate, not a CI job. `mobile/android/audit.sh` runs it:

```bash
cd mobile/android
./audit.sh          # audits every screen on both emulators and records it
./audit.sh --all    # the audit, then every module's other emulator tests
./audit.sh --check  # whether the audit saw the screens as they are now
```

Start `Pixel_7_API_37` and `Pixel_Tablet_API_37` first; the script starts and
stops no emulator. When the audit passes, it writes one line per emulator to
`.stride/.android-audit.record`, which git ignores: a digest of the sources
below, the emulator, the number of tests and the time. The digest covers the
app, the features, `core:designsystem` and `core:data`, the debug stub's API
and the shared fixtures it answers from, the audit itself, the build files of
the app, the features and `core:designsystem`, the convention plugins and the
versions (`screens` in the script). It leaves out the sign-in, push and network
code, which the stub stands in for, and the other modules' build files. An
audit that failed, ran nothing, skipped a test or saw a screen change under it
records nothing.

`test/android_checks.sh` runs `--check` before its other tests, and
`test/kanban/mobile/android_audit_gate_test.exs` runs it again, so
`after_doing` in the Android hook set refuses a task whose branch changes a
screen the audit has not passed on both emulators. A commit or a rebase that
changes no screen keeps the record good, and a branch that changes no screen
needs none. With another hook set on, that one test is skipped, on CI too.

android.yml leaves the audit out by its `@LocalGate` annotation. Everything
else in `src/androidTest` still runs there.

## The guards

- `test/kanban/mobile/android_accessibility_coverage_test.exs` reads the
  Kotlin sources. It fails when the app draws a screen, sheet, dialog or menu
  that `AuditedScreen` does not name, when no walk opens an audited one, and
  when a file draws a swipe or a pull with no TalkBack action beside it.
- `AccessibilityCoverageTest` in `:app` holds the audit to the shell's own
  types on the device, where there are no sources to read: a new destination,
  route or sheet does not compile there until it names its screen.
- `test/kanban/mobile/android_text_wrapping_test.exs` fails on a text drawn
  without `.wrapping()`, codes, paths and counts aside, and on anything a
  screen fades with an opacity.
- The `…AccessibilitySettingsTest` classes draw the screens on the JVM at the
  largest text and display size, in German and Japanese and with bold text,
  and find cut texts and broken words with `cutTexts()` and `brokenWords()`
  from `core:designsystem`'s test fixtures. The framework's own checks find
  nothing on Robolectric, so only an emulator gives their verdict.

## The exceptions

No check is turned off. The framework runs no target size check on a control
that touches any edge of what scrolls, a chip whose touch area overhangs its
row included, so `ScreenChecks` holds those to 48 dp itself. It counts each
such small target and each result the framework calls an error, and leaves out
only these, each for the checks and the kind of control it names:

- **An item cut by the edge its list or row scrolls towards** (target size and
  missing label): the top or foot of a list, either end of a row of chips.
  What is left on screen is no measure of its target. The audit pages down each
  list and steps along each row, so another step shows it whole, where it is
  checked.
- **A control beside a list that has been scrolled** (target size). The touch
  area of a row cut at the list's edge lies over it and hides part of it from
  the framework. The page before the scroll measured it whole.
- **Material's clock face in the Quiet hours dialog** (target size). Its AM
  and PM and its rings of hours size themselves and take no size from the app.
  At large text and in a low window the dialog takes typed digits instead.

A priority's dot is a colour for sight alone, as on iOS and on the boards;
TalkBack reads the priority as a word with the row it belongs to. That is a
choice of the design, not an exception to a check.

## Building a screen that passes

- Give each text style `.wrapping()`: it breaks a long word with a hyphen and
  fills its lines.
- Pull to refresh through `RefreshBox`, which adds TalkBack's **Reload**
  action. Give any other swipe a button or a custom action.
- Open a sheet with `StrideSheet`: its handle is a 48 dp target that TalkBack
  can dismiss, and `SheetBody` scrolls while `SheetButtons` stay in the window
  and wrap.
- Say a state in words. `VerdictPill` also swaps its dot for a check, a cross
  or a dash while the device corrects colours.
- Draw quiet text in `ink3`, never with an opacity.
- Add the screen to `AuditedScreen` and to a walk in `AuditWalk`.

TalkBack itself, read by ear, stays a manual test: the audit proves that a
label is there, not that the sentence is a good one.
