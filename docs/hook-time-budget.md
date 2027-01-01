# Hook Time Budget

This document is for contributors who change this repository's own
[`.stride.md`](../.stride.md), the `precommit` alias in [`mix.exs`](../mix.exs)
or anything that makes the test suite slower. It explains how the blocking
`after_doing` and `after_goal` hooks fit inside the Stride plugin's time budget,
what each line is for, and how to measure them again. Introduced by W2723, after
W2696's `after_doing` used 282 s of a 290 s budget and the `after_goal` hooks of
G526 and G527 timed out inside `mix precommit`, so their pushes never ran.

## How the budget works

The Stride plugin runs every command of one `.stride.md` section under **one
shared clock**. When the clock runs out, the running command is killed, the
rest of the section never starts, and the hook exits `124`. For a timed-out
`after_goal` that means `git push origin main` never runs, and the goal's
commits stay local.

The budget is resolved per section, in this order: the
`STRIDE_HOOK_TIMEOUT_OVERRIDE` environment variable, then the server's hook
timeout, then the plugin default. In plugin 1.88.0 the default is 600 s for
every section, and any value is clamped to 890 s.

A personal Claude Code settings file can set `STRIDE_HOOK_TIMEOUT_OVERRIDE`. A
value of 290 dates from when the plugin's ceiling was 290 s. With plugin 1.88.0
it *lowers* the budget from 600 s to 290 s. Whether to keep it is the
developer's decision, but `after_doing` no longer fits it: the suite has grown
to 30,960 tests. The layout below aims to finish in **70% of 600 s (420 s)**.

## The suite runs as three partitions

ExUnit runs every `async: false` module one at a time, after all the async
modules. That serial tail alone is about 740 s of test time, so a single
`mix test` cannot fit a 420 s target however fast the async half gets.

[`test/partitioned_test.sh`](../test/partitioned_test.sh) runs the suite as
four `mix test` runs at once, each in its own VM (three before W3488; the
heading keeps its number because links outside this repository may use it):

- Each VM gets a disjoint share of the test files, so each one runs about a
  quarter of the serial tail. Every test still runs exactly once, with its
  assertions unchanged.
- The script shares the files out by time, not by number. It does not use
  `mix test --partitions`, which gives every third file to a VM whatever the
  file costs: that left one VM running for almost twice as long as the others
  (see [The slowest tests](#the-slowest-tests)).
  [`test/partition_times.txt`](../test/partition_times.txt) lists the seconds
  of each file that takes 0.1 or more. The slowest file goes first, each to the
  partition with the least time so far. Each VM runs its async modules first and
  its serial ones after them, so the two kinds of seconds are shared out on
  their own: a file with serial tests by its serial seconds, any other by its
  async seconds.
- The files come from the disk, not from the list. A test file that is not
  listed counts as a fast one and runs, and a listed file that is gone is
  ignored. The script stops before any test when the shares do not add up to
  every test file exactly once.
- `config/test.exs` already names the database `kanban_test<N>` from
  `MIX_TEST_PARTITION`, so each VM has its own database. The `test` alias
  creates and migrates it, so the first run on a machine is slower.
- The script compiles once, with `--warnings-as-errors`, before the VMs start,
  so they never compile `_build/test` at the same time.
- Each VM gets `--max-cases` of twice the core count divided by the number of
  VMs, rounded up (4 on an 8-core machine). So the VMs together run about as
  many async tests at once as one `mix test` does. With ExUnit's default in
  every VM, three VMs ran three times as many. Timing-sensitive tests, such as
  ones with a fixed sleep or a PDF render, then failed in two of six runs.
- Each VM also runs with `+S` set to (`--max-cases` + 3) / 2 schedulers, 3 on
  an 8-core machine. `config/test.exs` sizes the Repo pool at twice the
  schedulers online, so with the default of 8 each VM opened 17 database
  connections and one run held 51. Two runs at once then passed Postgres's
  `max_connections` of 100, and every partition of both failed. With 3
  schedulers each VM's pool is 6, and one run of four VMs held 30 connections.
- It exits `0` only when every partition passes. Each partition is reported
  as soon as it ends: a failed one's full output, a passing one's summary
  lines.
- If it is killed, as a hook deadline does, it stops the VMs still running and
  prints the last 200 lines of each one's log, so a failure in a partition
  that had not been reported yet is not lost.
- It passes its arguments to `mix test`. `TEST_PARTITIONS` changes the number
  of VMs, `TEST_MAX_CASES` the per-VM concurrency and `TEST_SCHEDULERS` the
  per-VM schedulers. It is for the whole suite, so give it options only: a path
  would run in every partition. Run a few files with `mix test`.

Four VMs is the fastest count measured since the files are shared out by time.
Three took 397 s, because in the serial phase three VMs run only three tests at
once, which leaves most of 8 cores idle. Four took 358 s, with as many
database connections. Before, with the files shared out by number, three was the
fastest: one of four partitions drew most of the slow serial modules (W2723):

| VMs | Wall clock | Slowest partition's serial time |
|---|---|---|
| 1 (`mix test`) | 281-284 s | 198 s |
| 2 | 186 s | 142 s |
| 3 | 130 s | 90 s |
| 4 | 143 s | 102 s |

The 2-VM figure includes creating the partition databases for the first time.
These older counts were measured with ExUnit's default concurrency in every VM,
on the smaller suite of that time. The Measurements section below has the
figures with the per-VM `--max-cases`.

## after_doing

| Line | Why |
|---|---|
| `bash test/partitioned_test.sh --warnings-as-errors` | The whole suite, with the same `--warnings-as-errors` flag as the `precommit` leg |
| `MIX_ENV=test mix format --check-formatted` | `MIX_ENV=test` makes it reuse the test build the suite just compiled |
| `MIX_ENV=test mix credo --strict` | As above |
| `MIX_ENV=test mix sobelow --config` | As above. This is the repository's only static security scan in a blocking hook. `.sobelow-conf` sets `exit: :high`, so it fails the hook on a High confidence finding, or when sobelow cannot run; Medium and Low findings are printed and pass |
| `[ -z "$(git status --porcelain --untracked-files=all)" ] \|\| (git add -A && git commit ...)` | The task commit. It used to test `git diff --quiet HEAD --`, which ignores untracked files, so a task that only added new files made no commit. It now commits whenever anything, untracked files included, is left over |
| `m="$(git rev-parse --git-path stride-green-tree)"; ...` | Records the tree that was just tested green (see below) |

The hook sets no `MIX_ENV`, so before W2723 the format, credo and sobelow lines
ran in `dev`. `mix format` loads the HEEx formatter plugin, and loading a plugin
compiles the project in the current environment. So each `after_doing` compiled
`_build/dev` underneath a running `mix phx.server`, which also stops the dev
server's code reloader from seeing the change.

### The green-tree marker

The last line writes `HEAD^{tree}` to `.git/stride-green-tree`, the path
`git rev-parse --git-path stride-green-tree` names. It does this only when the
working tree is clean after the commit, checked with
`git status --porcelain --untracked-files=all` so that a
`status.showUntrackedFiles=no` setting cannot hide an untracked file.
Otherwise it deletes the marker, because then the tested content and the
committed tree differ. The marker sits inside `.git/`, so it is never tracked
and never makes the tree dirty.

The hook stops at the first failing line, so the marker is written only after
the suite and every static gate have passed and the commit has been made.

## after_goal

```bash
git checkout main
git fetch origin main
git rebase origin/main || { ...; exit 1; }
MIX_ENV=test mix do compile --warnings-as-errors + deps.unlock --unused + format + gettext.extract --check-up-to-date + dark_mode.scan + dark_mode.contrast --enforce + credo --strict
m="$(git rev-parse --git-path stride-green-tree)"; t="$(git rev-parse 'HEAD^{tree}')"; if [ -z "$(git status --porcelain)" ] && [ -f "$m" ] && [ "$(cat "$m")" = "$t" ]; then echo "...not re-run"; else bash test/partitioned_test.sh --warnings-as-errors || { echo "...not pushing"; exit 1; }; fi
git push origin main
```

`after_goal` used to run `mix precommit`, which ran the whole suite a second
time, right after the last task's `after_doing` had run it on the same code.
Now:

- **The `mix do` line runs every `precommit` leg except the suite**, in the
  alias's order, in `MIX_ENV=test` like the alias. The alias itself is
  unchanged, so `mix precommit` and the list in the
  [Stride development guidelines skill](multi-agent-instructions/stride-development-guidelines/SKILL.md)
  still mean what they did.
- **A dirty working tree stops the push.** After the `mix do` line, any change
  left in the working tree, untracked files included, makes the line print
  what is left and exit `1`, so the push does not run. A suite run on that tree
  would test content that `git push` does not send, and a leg that rewrites a
  file, such as `format` or `deps.unlock --unused`, would leave its rewrite
  unpushed and block the next `before_doing`.
- **The suite runs again unless the tree being pushed was already tested
  green.** On a clean tree, the suite is skipped only when the marker exists and
  names exactly `HEAD^{tree}`. That is the common case: the last task's
  `before_review` fast-forwards `main` to the task's commit, and the rebase is a
  no-op when `origin/main` has not moved.
- **Anything else runs the suite before the push.** That includes a rebase that
  brought in new commits from `origin/main`, a manual commit after the last
  `after_doing`, or a missing marker. A failed suite stops the section, so the
  push does not run.

A tree hash, rather than "did the rebase move `HEAD`", answers the question
that matters: was this exact content tested green? Each hook line runs in a
fresh shell, so no earlier `HEAD` survives from one line to the next anyway.

Two limits remain. Gitignored files never count as dirty, so a test that reads
an ignored input can see different content in `after_doing` and `after_goal`
on the same tree. And commits that a rebase brings in from `origin/main` get
`credo` and the suite in `after_goal`, but no `sobelow --config`, as before
W2723, because `precommit` has never run sobelow.

**The fallback costs a full partitioned suite on top of the static legs.** When
`origin/main` moved during the goal, `after_goal` runs the `mix do` line and then
the suite. The `mix do` line took 62 s in W2723, `credo` alone takes about 23 s
longer today, and the suite takes about 358 s, so the fallback needs about 445 s
of the 600 s. If it ever does not fit, it fails closed: the push does not run.

## Gates before and after W2723

| Gate | Before | After |
|---|---|---|
| Test suite | `after_doing` (`mix test`); again in `after_goal` (`precommit`) | `after_doing`, partitioned, with `--warnings-as-errors`; again in `after_goal` unless the pushed tree was tested green |
| `format --check-formatted` | `after_doing`, `dev` | `after_doing`, `test` |
| `credo --strict` | `after_doing`, `dev`; `after_goal` (`precommit`) | `after_doing`, `test`; `after_goal` (`mix do`) |
| `sobelow --config` | `after_doing` | `after_doing`, `test` |
| `compile --warnings-as-errors`, `deps.unlock --unused`, `format`, `gettext.extract --check-up-to-date`, `dark_mode.scan`, `dark_mode.contrast --enforce` | `after_goal` (`precommit`) | `after_goal` (`mix do`) |

Every gate still runs in a blocking hook before the commit or the push it
guards.

## Measurements

W3488 measured the whole `after_doing` section three times on an 8-core machine
with no other `mix test` running (checked with `pgrep -f "mix test"`), in seconds:

| Command | Before | After (three runs) | Median |
|---|---|---|---|
| Test suite (`test/partitioned_test.sh`) | 520, 536, 538 | 362, 349, 358 | 358 |
| `format --check-formatted` | not timed | 2, 2, 3 | 2 |
| `credo --strict` | 37 | 42, 39, 39 | 39 |
| `sobelow --config` | not timed | 5, 5, 4 | 5 |
| **`after_doing` total** | **569, 578, 586** | **411, 395, 404** | **404** |

The "before" totals are the hook's own record of the three tasks before W3488.
The "before" times of the suite are from the last of those and from two more
runs of the same tree. The time of each partition, shortest first:

| Run | Partitions | Longest against shortest |
|---|---|---|
| Before, three partitions | 273, 288, 520 | 90% longer |
| Before, three partitions | 293, 305, 538 | 84% longer |
| After, four partitions | 316, 330, 337, 356 | 13% longer |
| After, four partitions | 316, 330, 331, 344 | 9% longer |
| After, four partitions | 328, 338, 340, 355 | 8% longer |

A run without other programs beside it is the exception on a developer's
machine. Chrome starting slowly under load is what fails first: one PDF export
timed out in one of the twelve full runs made in W3488.

When W2723 introduced the partitions, the suite took 283.6 s as one `mix test`
and 129.4 s in three VMs, and the whole section 150.5 s.

### The slowest tests

Before W3488 the third partition took 520 to 538 s and the other two 273 to
305 s. A recorder of each module's start and end showed two reasons:

- **One async module ran alone for 136 s.** `Kanban.ClaudeSkillGateTest` held
  245 tests that each start the gate script, python and often git. It took 137 s
  on its own. ExUnit runs the tests of one module one after another, so the
  partition's other async modules had ended after 123 s and the serial phase
  could not start before 259 s. It is now seven modules of at most 15 s each in
  the same file. Each start of the gate also became 80 ms faster: Xcode's
  `python3` has no compiled copy of its standard library, so every start
  compiled it again, and the tests now give python a cache folder in `_build`.
- **The serial phase was 276 s, against 176 s and 172 s.** The third partition
  held more of the slow `async: false` files. These were the slowest:

| Test file | Serial seconds | Why |
|---|---|---|
| `metrics_pdf_controller_test.exs` | 38 | Each export starts a real Chrome |
| `mapping_test.exs` | 17 | A page load that the test holds on purpose takes 5 s to stop, three times |
| `comment_thread_component_test.exs` | 12 | 75 tests, each mounts the page; no single test takes over 0.6 s |
| `api/task_controller_test.exs` | 11 | 541 tests |
| `board_live/show_test.exs` | 10 | 266 tests, each mounts the board page |
| `legal_holds/database_guards_cost_test.exs` | 9 | Deletes a board of 10,000 tasks, twice |
| `agents_channel_activity_test.exs` | 9 | Waits up to 2 s for an agent to pass its silent limit |
| `agents_live_test.exs` | 8 | 80 tests, some with fixed waits of 0.4 s |
| `attachments/storage/s3_test.exs` | 8 | Lets a slow store pass its deadline, once for 4.5 s |

These tests are unchanged. What made the partition slow is that it held them
all, so the files are now shared out by time.

### Cold builds and a shared machine

Exploratory sessions measured the layout away from an idle, warm machine:

- **A cold `_build/test`** (after `mix clean`, or a `deps.get` that brings in
  new versions) adds a compile of about 85-90 s before the first test. Three
  cold runs of the whole `after_doing` section took 246 s, about 278 s and
  more than 290 s. That was with the suite of W2723 and has not been measured
  again. Added to today's time, such a compile still fits the 600 s default,
  with about 105 s to spare.
- **Two `after_doing` runs at once** passed Postgres's `max_connections`
  before the scheduler cap, peaking at 103 connections, and failed every
  partition of both. With the cap, two runs 30 s apart peaked at 67
  connections in all, dev server included, and none was refused. That was with
  three VMs. Four hold as many: one run adds about 30 connections to the dev
  server's 17, so two runs need about 77.
- **Two runs at once still share the partition databases**, because both
  name them `kanban_test1` to `kanban_test4`. A test that commits data outside
  the sandbox can then see the other run's rows: in that overlapped pair, the
  second run failed two such tests and exited `1`. Two plain `mix test` runs
  share `kanban_test` the same way, so this predates W2723, and the gate fails
  rather than passing.
- **Another session recompiling `_build/test`** while the suite runs fails
  thousands of tests with "module ... is not available". A single `mix test`
  is exposed the same way, so this predates W2723.
- **Timing-sensitive tests can still fail under load**, for example a ChromicPDF
  render timing out right after a cold build. The gate fails, which is the safe
  outcome, and the failing partition's full output is printed.

## The iOS hook set

Work on the native iOS app uses its own hooks, in [`.ios_dev.md`](../.ios_dev.md).
Switch to them, and back to the Stride set, from the repository root:

```bash
./ios_dev.sh
```

```bash
./stride_dev.sh
```

Each script copies its set over `.stride.md`, as `./plugin_dev.sh` does for
plugin work. `.stride.md` is tracked, so in iOS mode it shows as modified. Leave
it modified: the iOS lines exclude it from their clean-tree checks and from the
task commit, and they keep it through the pull and the rebase with `--autostash`.
After each of those they run `./ios_dev.sh` again, which also picks up a new
`.ios_dev.md`. Don't commit `.stride.md` in this mode.

What differs from the Stride set:

| Hook | Difference |
|---|---|
| `before_doing` | Ignores a modified `.stride.md`. The dependency and security checks are the same |
| `after_doing` | Runs `test/ios_elixir_checks.sh`, then commits everything except `.stride.md`. It writes no green-tree marker and runs no iOS tests |
| `before_review`, `after_review` | None |
| `after_goal` | Ignores a modified `.stride.md`. The `mix do` legs, the dirty-tree check, the suite check and the push are the same. It runs no iOS tests; CI runs them after the push |

A task runs its changed suites with `mix ios.test` before the completion,
outside the hook: the whole suite takes longer than Claude Code's 900-second
hook limit, and a killed hook does not block the completion (W2797, W2817).
The whole scheme runs once before a TestFlight build; the
hook stopped checking a whole-scheme record in W3012.
[iOS CI](ios-ci.md#the-local-gates-record) has the details.

[`mix ios.test`](ios-mix-tasks.md#running-the-tests) first checks the Swift the
task adds against the [iOS lessons](ios-mix-tasks.md#checking-the-lessons), in
about a second, and fails before it builds when a line breaks one. Then it
generates the project from `mobile/ios/project.yml` and runs the whole `Stride` scheme on an iPhone 17
simulator. Set `IOS_SIMULATOR` to use another one. It fails when `xcodebuild`
fails and also when no Swift Testing test ran. It needs a Mac with Xcode and
XcodeGen.

[`test/ios_elixir_checks.sh`](../test/ios_elixir_checks.sh) looks at everything
the task branch changed since it left `main`:

- When only `mobile/`, the app workflows (`.github/workflows/ios.yml`,
  `.github/workflows/ios-rerun.yml`, `.github/workflows/ios-release.yml`,
  `.github/workflows/android.yml`, `.github/workflows/android-rerun.yml` and
  `.github/workflows/android-release.yml`) and the `stride-ios` skills
  (`.claude/skills/stride-ios/` and its topic skills,
  `.claude/skills/stride-ios-*/`) changed, it runs the ExUnit tests that read
  those files, such as the fixture and contract checks. Every iOS task adds its
  lessons to those skills and nothing in the Phoenix app reads them, so they no
  longer cost each task the whole suite. Any other skill still does.
- The app's strings count as part of the iOS app: the msgid lists
  `lib/kanban/mobile/strings/msgids.ex` and each screen's
  `lib/kanban/mobile/strings/*_msgids.ex`, `priv/gettext/mobile.pot`, each
  locale's `mobile.po` and `test/kanban/mobile/strings_test.exs`. Nothing in
  the web app reads the `mobile` domain. When any of them changed, it runs the
  same tests, then `format --check-formatted` and `credo --strict` on the
  Elixir files among them. This saves the minutes that the whole suite takes
  (the measurements above) on every task that adds a visible string. The web's
  own `.po` files and the code in `lib/kanban/mobile/strings.ex` still run the whole suite.
- The guard tests the script lists count as part of the mobile apps too: a
  change to one runs the same tests, plus the format check and credo on it.
  `docs/**/*.md` and `README.md` count as well; a change to one of them, or to
  a test in the script's second list (every other test that reads `docs/` or
  `README.md`), adds that list's tests to the run (W2966).
- When anything else changed, or the branch's base cannot be found, it runs the
  partitioned suite, `format --check-formatted`, `credo --strict` and
  `sobelow --config`.

`after_doing` writes no green-tree marker, because a task that changed only the
iOS app did not run the whole suite. So `after_goal` runs the suite before the
push, unless an older marker from the Stride set names exactly the tree being
pushed. That is the fallback cost given above, about 445 s.

Times on one 8-core machine, one run each: `mix ios.test` took 35 s when little
had to be built, and the same `xcodebuild` call took 92 s in an earlier run. A task
that also changes Elixir code adds the Stride set's `after_doing`, measured at
404 s above. The two together fit the plugin's 600 s default.

## The Android hook set

Work on the native Android app uses its own hooks, in
[`.android_dev.md`](../.android_dev.md). Switch to them, and back to the Stride
set, from the repository root:

```bash
./android_dev.sh
```

```bash
./stride_dev.sh
```

The set is the iOS set with two names changed: it runs `./android_dev.sh` again
after the pull and the rebase, and its `after_doing` runs
`test/android_checks.sh` instead of `test/ios_elixir_checks.sh`. So
`.stride.md` stays modified and out of the clean-tree checks and the task
commit, exactly as in iOS mode, and the dependency and security checks,
`after_review` and `after_goal` are the iOS set's. Its `before_review` differs
in one way: when `main` moved since the task branched and the fast-forward
merge fails, it rebases the task branch onto `main` with `--autostash` and
merges again; a conflicting rebase is aborted and the hook fails (W2966).
Don't commit `.stride.md` in this mode.

| Hook | Difference from the Stride set |
|---|---|
| `before_doing` | Ignores a modified `.stride.md`. The dependency and security checks are the same |
| `after_doing` | Runs `test/android_checks.sh`, then commits everything except `.stride.md`. It writes no green-tree marker |
| `before_review` | When the fast-forward merge fails, rebases the task branch onto `main` and merges again; stops on a conflict |
| `after_review` | None |
| `after_goal` | Ignores a modified `.stride.md`. The `mix do` legs, the dirty-tree check, the suite check and the push are the same. It runs no Gradle checks; CI runs them after the push |

[`test/android_checks.sh`](../test/android_checks.sh) runs five steps and stops
at the first failure, so a failing check leaves the task uncommitted:

1. `MIX_ENV=test mix android.lessons`, which checks the Kotlin and Gradle lines
   the branch adds, and the lines it adds to the Elixir tests of the mobile
   generators, against the lessons in the `stride-android` skills
   (`lib/mix/android/lessons.ex`). It takes seconds and runs before Gradle, so a
   known mistake fails the hook before the slow step starts. It runs whether or
   not the Gradle project exists.
2. `mobile/android/audit.sh --check`, which says in about a second whether the
   accessibility audit passed on the screens as they are
   ([Android Accessibility](android-accessibility.md)). Only the next step's
   ExUnit test asked until W2865, whose completion failed on it a minute in.
3. `MIX_ENV=test mix test test/kanban/mobile test/mix/tasks/mobile test/mix/tasks/android`,
   the ExUnit tests of the mobile generators, also before Gradle. A stale
   generator test, such as `android_roles_test.exs` missing the entries of a new
   style in `lib/kanban/mobile/android_roles.ex`, fails in seconds here and not
   five minutes in, after Gradle (W2850). The Phoenix step runs the same tests
   again when it runs them at all.
4. The Gradle checks of the build job in
   [android.yml](../.github/workflows/android.yml), through the committed
   wrapper in `mobile/android`:
   `./gradlew ktlintCheck lintDebug testDebugUnitTest verifyRoborazziDebug assembleDebugAndroidTest`.
   `lintDebug` is Android lint, which no hook or CI step ran until W2859 found
   errors two earlier tasks had left. Lint can crash on code it passes a minute
   later, as it did in W2860. When its `lintAnalyze` tasks are all that failed
   and the log holds lint's own crash message, the script runs the Gradle checks
   once more. An error lint finds in the app never gets a second run.
   When the log says the Gradle daemon ran out of heap, as one that had also
   built the release bundle did in W2865, the script stops the daemon and runs
   the checks once more.
   `assembleDebug` is left out, because the unit tests compile the app.
   `assembleDebugAndroidTest` builds every module's test APK, as the emulator
   job's root `connectedDebugAndroidTest` does, so a test manifest that does not
   merge fails here and not only on CI (run 48552556484); it adds about a
   minute the first time and little after that. While
   `mobile/android/settings.gradle.kts` does not exist, the step prints that it
   is skipped, the same guard `android.yml` uses. W2825 created the project, so
   the step now runs on every task in this mode. A missing `./gradlew` fails
   the hook, and the script never falls back to a `gradle` on the `PATH`. A
   `gradle/wrapper/gradle-wrapper.properties` without `distributionSha256Sum`
   fails it too, since the wrapper would otherwise run whatever Gradle
   distribution it downloads unchecked. The step needs JDK 17, the version CI pins,
   and the Android SDK. A hook runs a non-login shell, which does not read the
   login profile that usually exports `ANDROID_HOME`, so when it is unset the
   step uses the SDK's default folder (`~/Library/Android/sdk` on macOS,
   `~/Android/Sdk` on Linux) and fails with a message when neither exists.
   Such a shell can leave `JAVA_HOME` unset too, and the `java` on its `PATH`
   is then the newest JDK, which draws times differently and fails screenshots
   recorded on JDK 17, so the step looks for a JDK whose `release` file says
   17 in `~/Library/Java/JavaVirtualMachines`,
   `/Library/Java/JavaVirtualMachines` and `/usr/lib/jvm`, and fails with a
   message when none is there (W2845).
5. The Phoenix checks, through `test/ios_elixir_checks.sh`. A change to
   `mobile/` (`mobile/android/` included), the three Android workflows and
   the stride-android skills runs only the ExUnit tests that read those files; anything else runs the
   whole partitioned suite, `format --check-formatted`, `credo --strict` and
   `sobelow --config`.

The emulator tests are in no hook: an emulator start alone uses much of the
budget. Before the completion, the task runs them by hand with
`mobile/android/audit.sh --all`, on the `Pixel_7_API_37` and
`Pixel_Tablet_API_37` emulators: the accessibility audit first, then the other
emulator tests of each module that has a `src/androidTest`. The hook only
checks, with `audit.sh --check` and in `android_audit_gate_test.exs`, that the audit passed on the screens
as they are ([Android Accessibility](android-accessibility.md)); that costs a
few seconds. CI runs the root `connectedDebugAndroidTest` on API 37 after the
push, without the audit.
[`mobile/android/CLAUDE.md`](../mobile/android/CLAUDE.md) names the emulator
tests too.

Times on one 8-core machine, measured for W3049 before the Gradle project
existed: the skipped Gradle step costs nothing measurable, and the tests that
read `mobile/` took 25 s, 23 s and 23 s warm (median 23 s, 664 tests). A
change outside `mobile/` costs the Stride set's `after_doing` instead, measured
above.

W2825 timed the Gradle step on the same machine once the project existed,
with the dependencies already downloaded. A cold run stopped the daemon,
deleted every `build/`, `.gradle/` and `.kotlin/` folder under
`mobile/android` and turned the build cache off; it took 51 s, 37 s and 41 s
(median 41 s). A warm run on a running daemon with nothing changed took 1 s
each time, since the configuration cache and up-to-date checks skip every
task. A first run on a new machine also downloads Gradle and the
dependencies, which these times leave out. Both fit the 290 s override and
the 600 s default. W2825's own changes reach `docs/` and `test/`, so its whole
hook ran the full Phoenix half after the warm Gradle step: 243 s in all, under
both budgets, but with less than a minute to spare on the override.

`lintDebug` joined the step after W2859. Timed once on the same machine, in a
checkout whose other Gradle checks had just passed, the first run with it took
28 s, part of it from the build cache, and the next, with nothing changed, 4 s.

## Keeping it in shape

- `.stride_dev.md` is the Stride-mode copy of `.stride.md` that
  `./stride_dev.sh` copies back over it. Make every hook change in both
  files, and keep their `after_doing` and `after_goal` sections identical. The
  contract test below checks this. `.ios_dev.md` keeps the same `mix do` line,
  dependency checks and `before_review`, so change those there too.
  `.android_dev.md` is `.ios_dev.md` with `./android_dev.sh` and
  `test/android_checks.sh` in place of the iOS names, and a `before_review`
  that rebases the task branch when `main` moved; change both together.
  `.plugin_dev.md`, the plugin-mode variant with empty hooks, is deliberately
  different.
- [`test/kanban/stride_hooks_contract_test.exs`](../test/kanban/stride_hooks_contract_test.exs)
  fails when the `mix do` legs drift from the `precommit` alias, or when a gate
  moves after the commit or the push it guards. It also runs the commit and
  marker lines in a throwaway git repository with a stub suite, so the skip
  condition and the dirty-tree refusal are tested, not just their wording. When you change the alias,
  change the `mix do` line in `after_goal` and the list in the development
  guidelines skill in the same commit.
- [`test/kanban/ios_hook_scripts_test.exs`](../test/kanban/ios_hook_scripts_test.exs)
  runs `test/ios_elixir_checks.sh` with a stub `mix`. It fails when a test names a
  `mobile/` path or an app workflow and is missing from the list in that script,
  and when a test reads `docs/` or `README.md` and is in neither of its lists.
- [`test/kanban/android_hook_scripts_test.exs`](../test/kanban/android_hook_scripts_test.exs)
  runs `test/android_checks.sh` with a stub `./gradlew` and a stub `mix`, so the
  skip, the order of the two steps and the stop on a failing Gradle check are
  tested.
- To measure again, check that no other `mix test` is running, then time each
  command on its own, three times, and compare the median with 70% of the
  budget in force.
- The script prints how long each partition took. When the slowest takes more
  than 25% longer than the fastest, run
  `bash test/partitioned_test.sh --record-times` on an idle machine and commit
  `test/partition_times.txt`. It writes the list again from that run, and only
  when every partition passed. Never put the option in a hook: the hook commits
  whatever is left in the tree. A new test file needs no entry before then.
- An async module runs its tests one after another, and `mix test` starts the
  modules in random order. So one long module that starts late keeps its
  partition in the async phase while nothing else runs beside it. Split a
  module that takes more than about 15 s on its own.
- When the suite grows back towards the target, the next levers are the
  slowest `async: false` modules, which `test/partition_times.txt` names in its
  first column, and a fifth partition. Before adding one, check Postgres's
  connections and the timing-sensitive tests, as both failed that way before.
