---
name: stride-android
description: Use when writing, testing, reviewing or completing any change under mobile/android/ in the Stride repository (Kotlin, Compose, the Gradle build, build-logic, the version catalog, resources, the JVM, screenshot and emulator tests). Holds how a task goes here, which the android-skills plugin cannot know - the Gradle build and its pins, the hook mode, the emulators, generated files, the review and the lessons earlier tasks paid for - and names its three topic skills (stride-android-testing, stride-android-design, stride-android-data). Load it alongside android-skills:android-dev and the android-skills the change needs, before the first change.
---

# Stride Android

This skill holds how an Android task goes in this repository and on this Mac,
which the general `android-skills:` skills cannot know. Load it with
`android-skills:android-dev` and the specific skills the change needs (the
Skill map below names them by path), before the first change. The rules files
come first: [mobile/CLAUDE.md](../../../mobile/CLAUDE.md) and
[mobile/android/CLAUDE.md](../../../mobile/android/CLAUDE.md) say what the app
must do, and section 13 of
[the design](../../../docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md) has the
platform choices. Where a plugin skill and the project disagree, the project
wins: its pins, its module layout and its conventions.

## The topic skills

The rest is split by topic. Load the ones the change needs, alongside this one:

- `stride-android-testing`: JVM tests on Robolectric, Roborazzi screenshots, the emulators, break-its, CI's jobs. Every task.
- `stride-android-design`: strings in all seven locales, the generated colour scheme and type, the fonts, accessibility, the design artifact. Any visible text or screen.
- `stride-android-data`: the generated client, tokens and the Keystore, sign-in, the cache, live updates, push, and what the iOS app learned about each. Any change in `core:network`, `core:auth`, `core:data` or `core:push`.

## Before you write

**Plan**
- Name the design screen the task builds and read its section of the design; list every element and state it shows and give each a field in the screen's `UiState` before coding, as the iOS app's `ReviewContent` does (W2796).
- Dispatch the planner on a medium task, as the decision matrix says. W2825 was estimated medium and came out large (150 minutes), and so did W2829, a screen with a Keystore key, a browser and four states: say so to the user as soon as a task outgrows its size, not at the end. Size the task at claim from its acceptance criteria, not from the complexity field: each criterion that names the cache, live updates or a second board adds a module. When that size is past the estimate, say so in the handoff record before building; the skill gate refuses the first `stride-android-reviewer` dispatch on a branch of more than twice `estimated_files`, or of more Android modules than `key_files` name, until `.stride/.size-<task>.md` names the modules, the file count and the new size (W2838), and then until the coordinator has told the user and written `size ok (told the user, YYYY-MM-DD)` in `.stride/.review-cap-<task>`: a runner hands back with the size record instead of building on. W2839 grew from 3 to 5 files to about 83 and the user heard after three hours (W2839).
- Plan a fixture state and a test for each edge case the task names, on the screen as well as in the view model (a screenshot or a Compose UI test); a view-model test alone failed an iOS review (W2802).
- Put no side project inside a task. A defect the task finds in earlier work is fixed in the task, with its own tests: W2825 fixed W3049's `test/android_checks.sh`, which missed `ANDROID_HOME` in the hook's shell.
- When a class decides what a failure means (retry, keep, clear, sign out), write a table before coding: every call that can throw, each exception it throws, and what it causes; give each cell a test, and check the table against the code before the first review. Without one, W2827's reviewer found one more mis-sorted layer per round, three rounds running, as W2966 did (W2827).
- When the task maps a design source to code (the theme, a `core:designsystem` component, a screen), read that source in full before coding, every `[data-platform="android"]` rule in `stride-mobile.css` that sets a value the task sets, and write the mapping as a table: the design's rule, its value, and the role, slot or parameter that carries it or the departure. Check the table against the code before the first review. W2830 mapped the roles first, and its reviewer found a new mismatch in another artboard in each of five rounds (W2830). Write the table yourself after opening each board with `mcp__claude-artifacts__read_file`, and never ask the Plan agent for it: it has no artifact tools, so its W2832 table came from the iOS code, nobody checked its "(verify)" rows, and they became 13 of round 1's 26 findings. The skill gate refuses the Android review on a branch whose Kotlin draws until a board has been read since the claim (W2832).
- When the task adds or changes a generator in `lib/kanban/mobile/` that writes text into a file (XML, Kotlin, JSON), write a table before coding of the input shapes no shipped value has: empty, whitespace only, invisible only (U+200B, U+FEFF, U+2060, U+00AD, U+200E, U+2800, U+3164), a control character the format cannot carry (NUL, a vertical tab, a carriage return), a lone `%`, a leading `@` or `?`, a backslash, a quote, a blank line. Give each a refusal or an escape with its own test, and check the table against the code before the first review: the exploratory step probes these shapes after the task review, and a refusal it finds missing costs a second task review and security round (W2831).
- Document what a module does and the rule for what it leaves out, never a list of everything it does not do: a list that claims to be complete is checked against the whole design in every round. W2830's "what the theme does not give" list drew 14 findings in rounds 4 and 5 (W2830).
- Add a dependency only when the task uses it. W2825 researched lifecycle, `androidx.hilt`, core-ktx and Espresso and left them for the tasks that need them.

**Gradle and the build**
- Run Gradle from `mobile/android` through `./gradlew`, with `JAVA_HOME` on JDK 17 and `ANDROID_HOME` set; never a `gradle` on the PATH, and never write `local.properties` (W2825).
- AGP 9 builds Kotlin itself: never apply `org.jetbrains.kotlin.android` or `kotlin("android")`, and never use kapt; Hilt and every annotation processor run on KSP `lesson:kotlin-android-plugin` `lesson:kapt`
- A module build file applies the convention plugins by id (`stride.android.library`, `stride.android.compose`, `stride.android.hilt`, `stride.android.roborazzi`) and names no version; a version goes in `gradle/libs.versions.toml` `lesson:plugin-version`
- Pin every new version exactly, at the latest stable release, with the date in the catalog's comment; `android_project_test.exs` fails on a range, `+` or `latest`, and android.yml fails unless `agp = "X.Y.Z"` is a whole line (W2825).
- Put a shared build setting in `build-logic` (`StrideAndroid.kt` and the convention plugins), never in one module's build file.
- Keep `compileSdk 37` with `compileSdkMinor 2`: Compose 1.13.1's AAR metadata needs 37.1 or later, and `checkDebugAarMetadata` failed until the minor was set. The target stays 37 (W2825).
- Keep `kotlin-metadata-jvm` at the Kotlin version on the KSP classpath until Dagger reads Kotlin 2.5 metadata: Dagger 2.61 bundles a reader for 2.4 at most (W2825).
- Add a module to `settings.gradle.kts`, the module list in `test/kanban/mobile/android_project_test.exs` and the design together; a feature or the widget depends only on `:core:` modules, and the build fails otherwise.
- Make a declaration `internal` unless another module uses it, and mark one another module uses `public` (`android-skills:modularization`). Every module but `:app` compiles in explicit API mode (the library convention plugin), so the compiler refuses a declaration or member with no visibility, or a public one with no return type; in `:app`, which no module uses, `mix android.lessons` asks for `internal` (W2966, W2834) `lesson:default-public`
- Match a path in build logic with `invariantSeparatorsPath`, never with `/` in `File.path`: the ktlint exclude missed `build\` on Windows until the review caught it (W2825).
- Before wiring a code generator or a new Gradle plugin into `build-logic`, run it once in a throwaway Gradle project under `.stride/` on the real input, and read its output and warnings (W2826).
- Write a resource name in lower case; aapt rejects a `.txt` in `res/font`, so the font licence lives in `src/main/assets/licenses/` (W2825).

**Kotlin and Compose**
- A composable renders the screen's `UiState` and sends events back; it takes the state and the callbacks (or a `@Stable` actions interface), never the view model, so it renders in a screenshot test without Hilt (`android-skills:android-dev`).
- A composable in a screen decides nothing: the view model picks the sentence a state reads as (a string resource or a text model in the `UiState`), never an `if`, `else` or `when` arm in the view naming `R.string` `lesson:view-sentence-choice`
- Give the `UiState` each Boolean a control needs (`canApprove`) and pass it as it is; `enabled = ` with a comparison, a negation, `&&`, `||` or a predicate is business logic in the view (W2836) `lesson:view-decision`
- Build a screen's text in the view model or a mapper with a string resource and the locale's formatter; no template, `String.format`, `.format(`, `NumberFormat` or date formatter in a composable's file (W2836) `lesson:view-formatting`
- An action not built yet is a disabled control from the `UiState`, never `onClick = {}` or an empty `clickable {}` (W2836) `lesson:empty-click`
- A doc comment gives its purpose and one rule, never a list item and never "each" or "every" over cases; where a rule must hold for every member, make the code hold it (W2830, W2835, W2836) `lesson:doc-list`
- Keep a doc comment to eight lines, its `/**` and `*/` included: the longer ones here listed what the code already says, and each listed case was one more thing a review checked (W2830, W2835, W2836) `lesson:doc-length`
- Collect state with `collectAsStateWithLifecycle()`, never `collectAsState()` `lesson:collect-as-state`
- Refresh on a return to the front from the activity's `onStart`, marking the view model away in `onStop` only when `!isChangingConfigurations`, so a rotation or a window resize loads nothing again; give the start after a stop, a second start with no stop and the configuration change a test each (`ShellViewModel`, `ShellRefreshTest`, W2833).
- Keep durable state in `UiState` and send one-shot effects (navigate, snackbar) through a `Channel(Channel.BUFFERED).receiveAsFlow()`, collected with `repeatOnLifecycle` (`android-skills:android-dev`).
- No `LiveData` in new code; `StateFlow` and `Flow` `lesson:live-data`
- Never `GlobalScope`; launch in `viewModelScope` or an injected scope `lesson:global-scope`
- Never `runBlocking` in app code; it blocks the main thread `lesson:run-blocking`
- Inject a `CoroutineDispatcher` (a Hilt qualifier) instead of naming `Dispatchers.IO` or `Dispatchers.Default` in a class, so a test can swap it `lesson:hard-coded-dispatcher`
- Call a private member extension (`PackageManager.servesCustomTabs`) through a lambda, never `::`: a reference to a member and an extension at once does not compile (W2837).
- Rethrow `CancellationException` from a broad `catch`; `runCatching` around a suspend call swallows cancellation (`android-skills:kotlin-coroutines`).
- Map platform and network errors to a domain error at the repository; none reaches a view model (`android-skills:android-data-layer`).
- The app does not log: a device token, refresh token, approval key or signature could reach Logcat; no `Log.*`, `println`, `printStackTrace` or `HttpLoggingInterceptor` in app code `lesson:logging`
- Show every visible string through `stringResource` from the generated `strings.xml`, never a Kotlin literal; a server value is shown as it comes (`stride-android-design` holds the lesson)

**Commands**
- Run `MIX_ENV=test mix android.lessons` from the repository root after each round of Kotlin or Gradle edits, and of edits to the Elixir tests in `test/kanban/mobile`, `test/mix/tasks/mobile` and `test/mix/tasks/android`; it checks the lines the branch adds against the `lesson:` ids here, and a `// lesson-ok: <reason>` (`# lesson-ok: <reason>` in Elixir) counts only on the flagged line or the line directly above. `test/android_checks.sh` runs it first.
- Run the checks the hook runs from `mobile/android`: `./gradlew ktlintCheck testDebugUnitTest verifyRoborazziDebug assembleDebugAndroidTest --console=plain`; the last builds every module's test APK, as CI's root `connectedDebugAndroidTest` does, which a run of named modules' emulator tests does not (run 48552556484). `./gradlew ktlintFormat` fixes most ktlint findings; read what it changed.
- Give a flagged line in an annotated or expression-bodied function a block body with the `// lesson-ok` on its own line inside it: `ktlintFormat` moves a comment above the annotations, and refuses one after `=`, so the comment no longer sits directly above the flagged line (W2828).
- Run one module's or one class's tests with `./gradlew :app:testDebugUnitTest --tests 'com.stridelikeaboss.app.SmokeTest'`.
- Record changed screenshots with `./gradlew recordRoborazziDebug` on this Mac and commit the images with the change (`stride-android-testing`).
- Run `./gradlew :app:connectedDebugAndroidTest :core:auth:connectedDebugAndroidTest` on the `Pixel_7_API_37` and `Pixel_Tablet_API_37` emulators, one at a time, whenever a `src/main` file or a dependency changes in `:app` or any `core:*` module; skip it only for tests, docs or debug-only fixtures, and say which in the completion notes (`stride-android-testing`, W2826). `app` and `core:auth` (W2827) have `src/androidTest`; name each module, since the root task builds a test APK for every module, and one stalled for 13 minutes in W2966. CI runs the root task.
- When a backgrounded Gradle run's log stops growing for three minutes, run `./gradlew --stop` and start it again (W2966).
- When `kspDebugKotlin` or `kspDebugUnitTestKotlin` fails with "Number of loaded files in snapshots differs", `test/android_checks.sh` cleans each failing module and reruns the checks once; by hand, run that module's `clean` (`./gradlew :app:clean`), since a plain rerun fails the same way (W2826; the unit-test task since W2838). When the rerun fails the same way after the clean, run `./gradlew --stop` and run the checks again: the error survives a clean on the same daemon (W2838, W2840).
- Watch a long background batch with Monitor on its end only (an until-loop on its final line or a done marker), never `tail -f` piped to `grep` on per-item lines, which wakes you for every item (W2826). A task runner or other subagent waits for its own batch in the foreground (an until-loop on the end marker, within the Bash timeout) and never ends its turn on a wait: an ended turn returns no handoff record, and W2837's runner sat idle 9 minutes until the coordinator noticed.
- Run `./gradlew ktlintFormat` after each batch of new Kotlin files, before `ktlintCheck` or a test run: the style here refuses trailing commas and wants one argument per line once a call wraps (W2966). Run it again before every reviewer dispatch: W2839's round 2 raised a high finding on about 35 unused imports left by splitting a file, which ktlint had not seen; `mix android.lessons` now names each import whose name appears nowhere else in a changed file (W2839) `lesson:unused-import`
- Run anything over two minutes in the background and never under a `timeout`: a killed Gradle run has to be run again from the start.
- After changing `mobile/shared/`, run `MIX_ENV=test mix mobile.strings`, `mobile.tokens` and `mobile.api`, then `test/kanban/mobile/` and `test/mix/tasks/mobile/`.
- When an Android CI run fails, dispatch the `stride-android-ci-triage` agent with the run id; do not read the logs in the main context.
- Edit a mapped file with the Edit tool; use a `python3 -I` script only for a break-it or a bulk change the Edit tool cannot make, and never `ruby -e`. The skill gate warns on a script, `sed -i` or `cat >` that writes a mapped file and does not restore it in the same command with `cmp`, `git diff --exit-code` or a copy back (W2813, W2966, W2826).

**Hooks**
- Switch hooks with `./android_dev.sh` and back with `./stride_dev.sh`; never commit or "fix" the modified `.stride.md`.
- `after_doing` runs `test/android_checks.sh`: `mix android.lessons`, then the Gradle checks, then the Phoenix tests that read `mobile/`. A Gradle step that passes in your shell can fail in the hook's: the hook runs a non-login shell, which did not export `ANDROID_HOME` until the script learned to fall back to `~/Library/Android/sdk` (W2825). When you change the script, run it as the hook does: `env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin bash test/android_checks.sh`.
- Expect the Gradle step to take about 40 seconds cold and a second warm; the whole hook took 243 seconds when the change left `mobile/` and the full Phoenix suite ran (W2825, `docs/hook-time-budget.md`).
- Keep the task inside `mobile/`, `android.yml`, the Android skills and the mobile string files, so the Phoenix half stays on its fast path. A task that adds or changes a generator in `lib/kanban/mobile/` leaves `mobile/`: plan the full Phoenix suite in `after_doing` (about 6.5 minutes in W2826) and report the size change at planning.
- Push before completing only with the user's word: W2825 pushed its branch early, with permission, so android.yml could run on it.
- Keep scratch copies and notes in the session scratchpad: `after_doing` commits with `git add -A`.
- Write Elixir that passes credo the first time (pipes, ABC size under 20), and run `MIX_ENV=test mix format` with `MIX_ENV=test mix credo --strict` on every new or changed `.ex` and `.exs` file before the first review and again after each later edit to one: `after_doing` checks formatting only after the Gradle checks and the ExUnit tests, about 5 minutes in (W2971, W2835).
- Run `python3 -I .claude/skills/stride-ios/scripts/check_complete.py <payload.json>` on every completion payload and send only after it prints `payload ok` (W2970).
- After every completion, check `git log -1` and `git status`; if the commit is missing, run `bash test/android_checks.sh`, commit with the hook's command, then finish `after_goal` (W2797).
- Give a new `docs/*.md` its `docs/README.md` entry in the same change (W2971).

**Generated files**
- Never edit `mobile/shared/` copies, core:network's `openapi.json` (written by `mix mobile.api`), the generated `strings.xml` files, the app's `res/xml/locales_config.xml` (the per-app language list `mix mobile.strings` writes with them, W2831), or core:designsystem's `DesignTokens.kt` (the colour scheme, type and radii, W2830) by hand; run their generator (`mix mobile.strings`, `mix mobile.tokens`, `mix mobile.api`). The API client is generated by the Gradle build into `core/network/build/` from that `openapi.json`, never committed (W2826). A task that needs another generated Android file adds its generator, as an Elixir module in `lib/kanban/mobile/` with a staleness test, as the iOS ones are.
- `app_name` is the one hand-written string, a non-translatable `Stride` (W2825).
- Keep the Geist fonts byte for byte the iOS files; `test/kanban/mobile/font_parity_test.exs` fails when they drift.

**Review**
- Dispatch the `stride-android-reviewer` agent after the last Kotlin or Gradle change and before `stride:task-reviewer`; the skill gate refuses the task-reviewer dispatch on a Kotlin or Gradle branch until it has run after the last such change. A test-only edit after the last round, each changed test proven in the break-it record, needs no new round (W2841, the user, 2026-12-16).
- The `stride-android-reviewer` reviews the app's code, tests and screens only, never `README.md`, `docs/`, the skills or the break-it record. Fix those yourself once, after the last reviewer round and before the task review; a change to them alone needs no new reviewer round. W2829's rounds 2 to 5 went on them (the user, 2026-12-10).
- Send the first review expecting no findings: the user expects a review to come back clean in one or two rounds because the work was thorough and accurate, and six rounds is the ceiling for a task that went wrong (the user, 2026-12-09). Before round 1, check the whole diff, the Elixir, tests and docs too, against every line of this checklist, `references/skill-review.md` and `references/review-rules.md`, and run `MIX_ENV=test mix android.lessons`; 21 of the 24 findings in W2830's first round broke rules already written here (W2830).
- Fix a finding by its rule: search the whole branch diff, in every language, for each other instance and fix them in the same pass. W2830 removed the comment banners round 1 named in one file, and round 2 found four more in the next (W2830).
- After two rounds have returned since the claim, the skill gate refuses a third until the user raises the cap. Write in one line why two did not converge (a source not read in full, a rule fixed in one place, a list that claims to be complete, code added outside the task), and as a runner hand back to the coordinator with the open findings, that line and the size record; the coordinator asks the user and writes `cap: N (user, YYYY-MM-DD)` in `.stride/.review-cap-<task>` only on their word. W2839's dispatch said one or two rounds and rounds 3 to 6 still ran (W2830, W2839).
- Make the skill edits the task's change needs before the first review, and after it change a `SKILL.md` only for a finding that names it: a changed `SKILL.md` is loaded again, and after a compaction no earlier load counts, so load every skill the gate's reminder names in one message before the next edit. W2830 reloaded 54 times after 6 compactions and 13 times after skill edits (W2830).
- List the lines changed since the previous round in every dispatch after the first; the reviewer reviews those and confirms the earlier findings (W2830).
- Run at most the rounds `.stride/.review-cap-<task>` allows (2 unless the user raised it), never more than 6, and name each "round N of 6" in its dispatch (the user, 2026-12-09). Fix every finding in rounds 1 to 5, the low ones too. After round 6, fix every high and medium finding and every low one that is a change to a doc comment, a doc, a test name or one line; leave as a follow-up in the completion notes only a low finding that needs new code or a decision, and dispatch once more limited to the fixed lines, since the gate needs a run after the last change. `stride:task-reviewer` reads the same lines and rates them itself: three low wording findings left after round 6 came back from it as one important and two minor, and cost a second task review (W2830); W2966 ran seven rounds and W2828 six plus three confirmations.
- Before each new round, recheck every doc comment that states a value the fixes changed; W2828's rounds 5 and 6 found only doc comments its own fixes had made stale (W2828). Break the tests the rounds added or changed once, after the last round and before the task review (W2836).
- Before the task review, search the Android skills, their references, the CLAUDE.md files and `docs/android-*.md` for every test, screen and value the branch renames or changes, and fix each; check a guard test a fix adds against the guard rules in `references/skill-review.md` before the next round (W2829).
- Dispatch the last reviewer round with the Agent tool, never by resuming an earlier run through SendMessage: the gate counts only a dispatch that starts after the last change (W2970).
- Write the break-it record `.stride/.break-it-<task>.json` for every test the task adds or changes before the first review, and name it in the `stride:task-reviewer` dispatch; the skill gate refuses both reviews until each test has an entry, and only the task reviewer reads the entries (`stride-android-testing`, W2825, W2826).
- Write the `references/skill-review.md` lines once, after the last `stride-android-reviewer` round, merging each with any existing line it repeats (W2826).
- Before the first review, quote each acceptance criterion and each "say so in <file>" in the task's description, and write beside each the file and line that meets it; one with no line is not done (W2966 missed a sentence its description asked for in `docs/api/oauth.md`).
- Check every task id a comment credits with `git log -S`: W2825 credited android.yml's AGP check to W2780, a docs task, when W2775 added it.
- When a value changes, change every file that states it: README still said API 35 after W2825 moved the emulator to 37 (`references/review-rules.md`).
- At the exploratory step, dispatch a charter only when source and a `MIX_ENV=test mix test` probe answer all of it (a generator's refusals, a staleness test's gaps, a workflow's path filters). `exploratory_env` reaches the Phoenix dev server and the explorer holds no emulator, so a charter with one question about what a device draws ends `no_observation_surface` and is recorded not performed whatever it probed. Record a charter whose question is a rendered view (a border's contrast on a Material component, the launch window, a wallpaper's colour), whatever `surface` the charter-generator gave it, as a human responsibility without dispatching it, and name beside it the screenshot or JVM test of the task that covers the edge case (W2830).

## Skill map

The skill gate needs these skills loaded before an edit of each path; a file
needs every row it matches. The map is `.claude/skill-map.json`, and
`test/kanban/claude_skill_gate_test.exs` keeps this table in step with its
Android and Phoenix rows.

| Paths | Skills |
|---|---|
| `mobile/android/**` | `stride-android`, `stride-android-testing`, `android-skills:android-dev` |
| `mobile/android/**/*.kt` when the text matches `@Composable\|androidx\.compose` | `android-skills:compose` |
| `mobile/android/**/*.kt` when the text matches `suspend \|kotlinx\.coroutines\|viewModelScope\|CoroutineScope\|Dispatcher` | `android-skills:kotlin-coroutines` |
| `mobile/android/**/*.kt` when the text matches `Flow<\|StateFlow\|SharedFlow\|Channel<\|\.collect\b\|flowOf\|stateIn` | `android-skills:kotlin-flows` |
| `mobile/android/**/src/test/**`, `mobile/android/**/src/androidTest/**`, `mobile/android/**/src/testFixtures/**` | `android-skills:android-testing` |
| `mobile/android/**/*.gradle.kts`, `mobile/android/gradle/**`, `mobile/android/build-logic/**`, `mobile/android/gradle.properties` | `android-skills:android-gradle-logic`, `android-skills:modularization` |
| `mobile/android/feature/**`, `mobile/android/core/designsystem/**`, `mobile/android/widget/**`, `mobile/android/app/src/main/res/**`, `mobile/android/**/res/values*/strings.xml` | `stride-android-design` |
| `mobile/android/feature/**/*.kt`, `mobile/android/core/designsystem/**/*.kt`, `mobile/android/widget/**/*.kt` | `android-skills:android-ux` |
| `mobile/android/core/{network,auth,data,push}/**` | `stride-android-data`, `android-skills:android-data-layer` |
| `mobile/android/**/*.kt` when the text matches `DataStore\|dataStore` | `android-skills:datastore` |
| `lib/**/*.ex`, `test/**/*.ex`, `test/**/*.exs`, `config/**/*.exs`, `priv/**/*.exs`, `**/*.heex`, `mix.exs` | `stride-development-guidelines`, `elixir-phoenix-guide:elixir-essentials` |
| `test/**/*.ex`, `test/**/*.exs` | `elixir-phoenix-guide:testing-essentials` |
| `lib/kanban_web/**`, `**/*.heex` | `phoenix-framework`, `elixir-phoenix-guide:phoenix-liveview-essentials` |
| `priv/repo/migrations/**` | `elixir-phoenix-guide:ecto-migrations-safety` |
| `assets/**` | `stride-development-guidelines` |

Exempt: `**/*.md`, `docs/**`, `.stride/**`, `.claude/**`, `mobile/android/**/build/**`, `mobile/android/.gradle/**`, `mobile/android/.kotlin/**`.

## References

- [references/working-a-task.md](references/working-a-task.md): how W2825 and W3049 went, what each cost and what the review found; read when planning a task.
- [references/build.md](references/build.md): the Gradle build, the convention plugins, the pins and the decisions behind them; read before changing a build file or adding a dependency.
- [references/commands.md](references/commands.md): Gradle tasks, the emulators, the hook script and the mix tasks in full; read before a test run.
- [references/review-rules.md](references/review-rules.md): what Stride's task reviewer counted against an Android task, and the iOS rules that apply here too; read before the review.
- [references/skill-review.md](references/skill-review.md): every finding the `stride-android-reviewer` has made, kept for the next review; the agent reads it, and read it while writing Kotlin.

## After each task: improve

The user's loop for every Android task: use the skills, agents and hooks;
after completing the task, find what went well, what went wrong and how to do
better; change the skills, agents and hooks so the next task does better; and
use the changed ones on it. It is a self-improvement loop, not a log.

- Keep the round to about 5 minutes (the user, 2026-12-09): after the completion call and before the next claim, dispatch the `stride-android-retro` agent with the task id and the runner's transcript path; it returns at most 3 improvements, ranked by time lost.
- Make the skill and agent text changes yourself, inline; no second agent and no research.
- A mistake seen for the first time gets a skill line at the point the step happens, in the skill that owns the step. Only a mistake an earlier task already made gets a mechanism: a `lib/mix/android/lessons.ex` rule with its tests, or a hook, gate or agent step with its tests.
- Write what to do, never what happened: no log, no history, no file of reflections. A task id at the end of a line says where it came from.
- Correct or delete a line that misled the work; a skill that grows without pruning gets skimmed.
- Load each changed skill again, then commit the changes (`Improve the Android skills after W1234: …`) before claiming: `before_doing` refuses a dirty tree, and the skill gate refuses the claim until a commit after the task's `Completed task` commit changes the Android skills, agents, hooks or lessons rules (`docs/claude-skill-gate.md`).
- Run `MIX_ENV=test mix test test/kanban/claude_skill_gate_test.exs test/kanban/ios_hook_scripts_test.exs test/mix/tasks/android` and every test file the change adds, after changing the gate, the map, a lessons rule or a script; and add a new test file that reads `mobile/` or `.claude/` to `guards=` in `test/ios_elixir_checks.sh`, or `after_doing` fails on its absence (W2834).

## Keep this skill current

- When an Android task teaches something the android-skills and CLAUDE.md files lack, add it in the same task, after its last reviewer round, as one line here (with the task id, and `lesson:<id>` when `mix android.lessons` enforces it), or in the topic skill it belongs to; put the detail a line cannot hold in the matching reference file, as what to do. Rules the app must follow go in `mobile/android/CLAUDE.md`.
- When the lesson is a line of Kotlin or Gradle a pattern can catch, add a rule to `lib/mix/android/lessons.ex`, with a breaking and a keeping line in `test/mix/tasks/android/lessons_test.exs`.
- When the reviewer agent finds something, add it to `references/skill-review.md` in the same task, after its last round (Review above).
- Correct or delete a line that turned out wrong.
- The project skill gate (`docs/claude-skill-gate.md`) warns on an edit made before the skills in the Skill map are loaded, and refuses the task review until they are; load the skills it names and never turn it off, since only the user does.
- Edit a mapped file with the Edit or Write tool. A `python3` or heredoc script that writes counts every path it mentions as a target (W2971), unless each file it writes is a literal path under `.stride/`, `/tmp` or the scratchpad: build a completion payload there (W2966).
