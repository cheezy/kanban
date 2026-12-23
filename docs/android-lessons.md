# Android Lessons Check

This document is for anyone who works on the native Android app in
`mobile/android`, and for anyone who adds a lesson to the `stride-android`
skills. `mix android.lessons` checks the Kotlin and Gradle lines a branch adds,
and the lines it adds to the Elixir tests of the mobile generators, against
those lessons in a few seconds, before Gradle starts.

## Running it

```bash
MIX_ENV=test mix android.lessons
```

The `MIX_ENV=test` keeps the compile away from a running development server's
build. `test/android_checks.sh`, the Android hook set's `after_doing` check,
runs it first, and the task's runner runs it again before the task review.

It reads the lines of `.kt` and `.gradle.kts` files under `mobile/android` that
differ from `main`, the lines of `_test.exs` files under `test/kanban/mobile`,
`test/mix/tasks/mobile` and `test/mix/tasks/android` that differ, and every
line of an untracked one, so code that was there before is left alone. It never
reads build output (`build/`, `.gradle/`, `.kotlin/`), and reads comment lines
only for the lessons about doc comments.
`--base origin/main` compares with another branch. `--all` checks every line of
every such file, which shows where older code still breaks a lesson. Without
git, or when git fails, it says the lessons were not checked and passes.

Each line it fails names the file and line, the lesson's id, what to write
instead and where the lesson is written. A line that must break a lesson says
why in a comment, on the line itself or on the line above it:

```kotlin
// lesson-ok: the provider module is the one place that names Dispatchers
@Provides @IoDispatcher fun io(): CoroutineDispatcher = Dispatchers.IO
```

In an Elixir test the comment is `# lesson-ok: <reason>`.

A lesson that takes several lines, such as a loop and the assertion inside it,
is reported at its first line and is checked when the branch adds any line from
the first to the one that completes it. A changed line between an older loop
and its first assertion therefore counts as adding the loop. The lessons that
read a whole doc comment or a whole screenshot test report what they find at
its first line, and only when the branch adds a line of that doc comment, or a
shot of that state. A doc comment line keeps a lesson with `lesson-ok: <reason>`
anywhere in it.

The view lessons (`view-sentence-choice`, `view-decision` and
`view-formatting`) apply only to a file that declares a composable, so a view
model or a mapper in the same module may decide and format.

## The lessons

Each lesson applies only to the code where it holds. Main code that draws is
the `app`, `feature/*` and `widget` modules; the design system is
`core:designsystem`; core is the other `core` modules; tests are
`src/test` and `src/androidTest`; the build is every `.gradle.kts` file and
the convention plugins in `build-logic`; and the generators' tests are the
`_test.exs` files under `test/kanban/mobile`, `test/mix/tasks/mobile` and
`test/mix/tasks/android`.

| Id | Catches | Where |
|---|---|---|
| `literal-text` | A visible literal in `Text`, `contentDescription`, a snackbar, a toast or a notification | screens, design system |
| `joined-text` | A sentence built with `joinToString(", ")` or `" "` | screens, design system |
| `view-sentence-choice` | An `if`, `else` or `when` arm in a composable that names `R.string` or `R.plurals` | screens |
| `view-decision` | `enabled = ` with a comparison, a negation, `&&`, `\|\|` or a predicate in a composable | screens |
| `view-formatting` | A string template, `String.format`, `.format(`, a number or date formatter, or `toString() +` in a composable's file; a test tag or list key may build its own | screens |
| `text-style-copy` | `.copy(` of a `MaterialTheme.typography` or `StrideTextStyles` style that sets its size, weight, line height or letter spacing, in a file that declares a composable; the value goes into the generated styles | screens, design system |
| `feature-notice` | A function whose name ends in `Notice` declared in a screen module; a notice is core:designsystem's `StrideNotice` with a `StatusTone` | screens |
| `list-detail-scaffold` | `ListDetailPaneScaffold(` or `NavigableListDetailPaneScaffold(` in a screen module; a list beside its detail is core:designsystem's `ListDetailPane` | screens |
| `empty-click` | `onClick = {}` or an empty `clickable {}`: an action not built yet is disabled | screens, design system |
| `doc-list` | A list item (`-`, `+`, `•`, `1.`) in a doc comment | main code |
| `doc-length` | A doc comment over eight lines, its `/**` and `*/` included | main code |
| `hard-coded-colour` | `Color(0x…)`, `Color(red = …)`, a named `Color.Red` or `parseColor` | screens |
| `dynamic-colour` | `dynamicLightColorScheme` or `dynamicDarkColorScheme` | screens, design system |
| `font-size-literal` | `fontSize = 14.sp` instead of a theme text style | screens |
| `max-lines-one` | `maxLines = 1`, which clips at 200% font scale | screens, design system |
| `collect-as-state` | `collectAsState()` instead of `collectAsStateWithLifecycle()` | screens, design system |
| `live-data` | `LiveData` or `observeAsState` | main code |
| `global-scope` | `GlobalScope` | main code |
| `run-blocking` | `runBlocking` | main code |
| `hard-coded-dispatcher` | `Dispatchers.IO`, `Default` or `Unconfined` instead of an injected dispatcher | main code |
| `logging` | `println`, `Log.*`, `printStackTrace`, `HttpLoggingInterceptor` or Timber | main code |
| `default-public` | A top-level declaration with no visibility modifier | main code |
| `kotlin-android-plugin` | The Kotlin Android plugin, which AGP 9 replaces | build |
| `kapt` | kapt, which AGP 9 does not have; Hilt runs on KSP | build |
| `plugin-version` | A version in a build file instead of `gradle/libs.versions.toml` | `.gradle.kts` files |
| `sleep-in-test` | `Thread.sleep`, `SystemClock.sleep` or `TimeUnit.….sleep` | tests, test fixtures |
| `roborazzi-options` | A test's own `RoborazziOptions`, `changeThreshold`, `imageComparator` or `SimpleImageComparator` instead of `StrideRoborazzi.options` | tests |
| `screenshot-coverage` | A state a Roborazzi test shoots in fewer than its eight forms: light and dark, 100% and 200% font scale, phone and tablet. It reads each `capture(…)` call's `darkTheme` and `fontScale` and the `@Config` qualifiers above it; the call's other arguments name the state | tests |
| `loop-over-cases` | An assertion looped over cases with `.forEach {` | tests |
| `exunit-loop-over-cases` | An `assert` or `refute` inside a `for` or an `Enum.each` in an ExUnit test, where a module-level `for` around `test` is not one | generators' tests |

## The end of a session

After the lessons, the same command reads the app's main sources, with `--all`
or without it, for a class that wraps a `SignInStore` and passes its `signedIn`
straight through. A token store that lost its key signs the person out with no
refused refresh, so no `SessionCleanup` runs, and what the class keeps for the
session would outlive it. React to signed out there, as
`CacheWipingSignInStore` does. A class that keeps nothing says so with a
`// lesson-ok: <reason>` on the line named or directly above it.

It also names a feature's class that takes a `SavedStateHandle` and that Sign in
never clears, since the handle outlives the process and what it holds could open
for the next person. Give the class an `override fun forget()`, or clear it in
the `forget()` of a class that takes it, as `ReviewSessions` does.

## The behaviour matrix

Then it checks the behaviour test matrix of the branch's task, which it reads
from `.stride/.task-<task>.json`, the file the task reviewer reads. The branch
is named after the task; without that file, and with `--all`, it checks no
matrix. It fails when:

- a row is still `planned` although the Kotlin tests it names are written;
- a row is `passing` and its test class has no test of that name;
- two rows name the same test.

Only a test named as `feature:agents GoalViewModelTest: "an empty group"` is
looked up. To fix a row, PATCH the task's `behaviour_test_matrix`, then copy the
server's rows into that file. There is no `lesson-ok` for a row.

A "Contract / serialization" row marked `not_applicable` fails too when the
branch adds production code that stores or serializes data: a `@Serializable` or
`@Entity` class, a JSON encode or decode, `updateData`, or a value set in a
`SavedStateHandle`. Test that what is written reads back and name that test in
the row, or leave the line out with a `// lesson-ok: <reason>` on it or directly
above it.

## Values added to a loop around a test

Next, it checks the generators' tests the branch changes for a string added to
the list of a `for value <- ["…", "…"] do` around a `test`. Each value is a test
of its own, so each needs a proven entry in `.stride/.break-it-<task>.json` whose
`test` ends in the value, as `android_project_test.exs:410[StubSource]`. Without
that file, and with `--all`, it checks nothing. A list with anything but strings
in it is read for its strings alone, and a list held in a module attribute is
not read.

## States no screenshot draws

In each module where the branch changes a `*UiState.kt` or a
`*ScreenshotTest.kt`, and not with `--all`, it looks for a constructor's
`val …ing: Boolean = false`, such as `loadingMore`, that the rest of its
`*UiState.kt` reads and that no `*ScreenshotTest.kt` of the module sets to
`true`. Shoot the state, or say why it needs no screenshot with a
`// lesson-ok: <reason>` on the flag's line or directly above it.

## Public code nothing uses

Then, except with `--all`, it looks for a `public` Kotlin declaration that no
production code uses once the branch is done. Neither the compiler nor ktlint
reports one, and a test that still calls it keeps it looking alive. It looks up:

- each declaration on a line the branch adds, in a module's `src/main`;
- each declaration a production line the branch removes had used.

`:app`, which no module uses, has its own lesson (`default-public`). A use is a
name in any module's Kotlin outside `src/test` and `src/androidTest`, or in a
manifest. A comment, an import or an `override` is not a use, though importing
an object's member by name is. A member of an `object` or a companion is looked
up as `Owner.name`, and anything else by its name alone, so an unused one that
shares its name with something in use passes.

Delete what it names, with the tests that only call it. Code a later task will
call stays with a `// lesson-ok: <reason>` naming that task, on its line or
directly above it.

## A number left in another document

Last, except with `--all`, it looks for a number the branch changed in one
document or generator that another still states, such as "three colours". Change
the copy too, or name it with the reason it stays in `.stride/.stale-<task>.md`.

## Adding a lesson

The lessons are the rules in `Mix.Android.Lessons`
([`lib/mix/android/lessons.ex`](../lib/mix/android/lessons.ex)), and
`Mix.Lessons` ([`lib/mix/lessons.ex`](../lib/mix/lessons.ex)) is the engine it
shares with `mix ios.lessons` ([iOS Mix Tasks](ios-mix-tasks.md#checking-the-lessons)).
When a task adds a lesson to a `stride-android` skill that a pattern can catch,
add a rule there in the same task:

- Add a line that breaks it and a line that keeps it to
  `test/mix/tasks/android/lessons_test.exs`. A lesson that takes several lines
  is a `block_rule`, and its cases go in a test file of their own, as
  `test/mix/tasks/android/lessons_exunit_loops_test.exs` does. A lesson that
  reads a whole file is a `file_rule` whose function returns each finding with
  the lines it covers, as `Mix.Android.ScreenshotCoverage` and
  `Mix.Android.DocLength` do; their cases are in
  `test/mix/tasks/android/lessons_review_test.exs`. A line rule can be limited
  to files whose source matches a pattern (`in_files:`) or check comment lines
  (`comments: true`).
- Tag the rule's id as `lesson:<id>` in the "Before you write" checklist of the
  skill named at the start of its `lesson` text, so the lesson is read before
  the code is written as well as checked after.

The same test fails when a rule has no tag, a tag names no rule, two skills tag
one rule, or the `lesson` text names a different skill.
