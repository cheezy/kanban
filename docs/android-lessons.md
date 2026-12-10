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
runs it first, and the `stride-android-reviewer` agent runs it on every branch
it reviews.

It reads the lines of `.kt` and `.gradle.kts` files under `mobile/android` that
differ from `main`, the lines of `_test.exs` files under `test/kanban/mobile`,
`test/mix/tasks/mobile` and `test/mix/tasks/android` that differ, and every
line of an untracked one, so code that was there before is left alone. It never
reads build output (`build/`, `.gradle/`, `.kotlin/`) or comment lines.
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
and its first assertion therefore counts as adding the loop.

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
| `roborazzi-options` | A test's own `RoborazziOptions` or `changeThreshold` instead of `StrideRoborazzi.options` | tests |
| `loop-over-cases` | An assertion looped over cases with `.forEach {` | tests |
| `exunit-loop-over-cases` | An `assert` or `refute` inside a `for` or an `Enum.each` in an ExUnit test, where a module-level `for` around `test` is not one | generators' tests |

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
  `test/mix/tasks/android/lessons_exunit_loops_test.exs` does.
- Tag the rule's id as `lesson:<id>` in the "Before you write" checklist of the
  skill named at the start of its `lesson` text, so the lesson is read before
  the code is written as well as checked after.

The same test fails when a rule has no tag, a tag names no rule, two skills tag
one rule, or the `lesson` text names a different skill.
