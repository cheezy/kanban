# Stride Android: Stride review rules

What Stride's task reviewer counted against an Android task, and the iOS
review rules that apply to the Android app too. Read before the review.

## From Android tasks

- **Every new or changed test needs a break-it, the instrumented and ExUnit
  ones too.** W2825's review marked `LaunchTest.kt` and the seven new
  committable paths in `repository_layout_test.exs` as untested until a
  recorded break made each fail. Record the break, the failing output's key
  line and the restore in the completion notes before the first review
  (`stride-android-testing` has the method).
- **A credited task id must be the one that did it.** A comment credited
  android.yml's AGP check to W2780 (a docs task); `git log -S'agp ='` showed
  W2775. Check each id you write with `git log -S` or `git log --grep`.
- **A value the task changes is changed everywhere it is stated.** README
  said the emulator ran API 35 and that the build jobs were skipped, after
  W2825 changed both. Before the review, grep `mobile/`, `docs/` and
  `README.md` for every old value (an API level, a version, a job name, a
  module count).
- **Build logic must work on every OS a developer may use.** A path test with
  `/` in `File.path` misses Windows; use `invariantSeparatorsPath` (W2825).

## From iOS tasks, for Android

- Stride's fix-path classifier matches only lower-case `test/` and `tests/`
  paths, so a fix in `src/test/`, `src/androidTest/` or `src/testFixtures/`
  counts as a code fix: a module path such as `app/src/test/` contains
  `test/`, so check what the classifier saw before arguing about a second
  round.
- Never log, print or put in a screenshot fixture a device token, refresh
  token, approval key or signature.
- Show server text as plain text: no Markdown rendering, no `AnnotatedString`
  links, no HTML from a server field.
- The reviewer counts a one-line decision in a composable as business logic:
  `enabled = state.webUrl != null` or an `if (state.status == …)` that picks
  what to show. Give the `UiState` the Boolean or the target
  (`canOpenOnWeb`, `pendingScroll`) and test it in the view-model test; the
  composable only reads it. A system callback in an activity (a new intent,
  an App Link) hands its value to a model and acts on the answer.
- Each edge case the task names needs a test that shows it on the screen, not
  only in the view model: a screenshot or a Compose UI test of that state.
  Plan the fixture states with the screen.
- A defect found in earlier work is fixed in the task with its own tests,
  never filed as a new task; name it in the completion notes.
- Completion notes say what was verified and how (the commands, the
  emulators, the CI run id), and what was not.
