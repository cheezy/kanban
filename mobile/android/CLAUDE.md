# Stride for Android

The rules in [../CLAUDE.md](../CLAUDE.md) apply here too. This file adds the
Android ones. Section 13 of
[docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md](../../docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
has the platform choices behind them. Before any change here, load the project
skill `stride-android` (`.claude/skills/stride-android/SKILL.md`) with
`android-skills:android-dev` and the other `android-skills` the change needs:
it holds the build, hook mode, review rules and lessons that these rules leave
out, and names its three topic skills, `stride-android-testing`,
`stride-android-design` and `stride-android-data`, for the tests and
emulators, strings and screens, and the data layer and what the iOS app
learned about it. When a task teaches something new about working on this app,
add it to the skill it belongs to in the same task. Claude Code's skill gate
warns on an edit here until those skills are loaded, and refuses a task review
until the `stride-android-reviewer` agent has reviewed the changed Kotlin and
Gradle files; [docs/claude-skill-gate.md](../../docs/claude-skill-gate.md)
explains it. When an Android CI run fails, dispatch `stride-android-ci-triage`
with the run id. After each task, dispatch `stride-android-retro` and change
the skills, agents, hooks or lessons rules it shows would have prevented a
mistake; the gate refuses the next claim until a commit does.

- **Check the lessons as you write.** `MIX_ENV=test mix android.lessons` checks the Kotlin and Gradle lines you added against the lessons in the `stride-android` skills in seconds, and `test/android_checks.sh` runs it before Gradle. Fix each line it names, or say why the line must stay with a `// lesson-ok: <reason>` comment on it or above it. A new lesson that a pattern can catch gets a rule in `lib/mix/android/lessons.ex`, and its `lesson:<id>` tag in a skill's checklist, in the same task.
- **Support both themes.** Use the generated Compose colour scheme and typography, with no dynamic colour, and check every screen in light and dark before you finish.
- **Ship all seven locales.** Show every string through the `strings.xml` files generated from the `mobile` gettext domain, in de, en, es, fr, ja, pt and zh. Never put a user-visible literal in Kotlin. Check layouts at 200% font scale in German, where labels run longest.
- **Label everything for accessibility.** Give every control a TalkBack content description, support font scaling to 200%, keep touch targets at least 48 dp, and run the Accessibility Test Framework checks in the UI tests.
- **Keep business logic out of views.** Composables render `StateFlow` state from view models and send events back. Networking, auth, data and push belong in the `core` modules, and view models are tested against `mobile/shared/fixtures/`.
- **Regenerate after changing a source.** After the API contract changes, run `mix mobile.api` to check it and refresh `mobile/shared/openapi.json`, which the app build will turn into the Kotlin client with the Gradle OpenAPI plugin; after the tokens or strings change, run `mix mobile.tokens` or `mix mobile.strings`. Never edit generated files by hand.
- **Never commit build output or machine paths.** `build/`, `.gradle/` and `local.properties` are ignored.
- **Never commit signing material.** Keystores (`.jks`, `.keystore`) stay out of the repository.
- **Keep the names CI uses.** [android.yml](../../.github/workflows/android.yml) runs `assembleDebug`, `ktlintCheck`, `testDebugUnitTest`, `verifyRoborazziDebug` and, on an emulator, `connectedDebugAndroidTest` through the committed Gradle wrapper. Pin the Android Gradle Plugin in `gradle/libs.versions.toml` as `agp = "X.Y.Z"`, an exact version: the build job fails without it. The JDK and the emulator image are pinned in the workflow's `env` block; change them there. The emulator tests run in two identical steps, and the second runs only when the first failed: the emulator runner can fail before any test runs when Android's input service starts late, so a failure that repeats is real. Change both steps together, as `test/kanban/mobile/android_project_test.exs` checks, and drop the second once the runner's release waits for the input service.
- **Keep the module layout.** `settings.gradle.kts` includes `:app`, five core modules (`network`, `auth`, `data`, `designsystem`, `push`), six feature modules (`now`, `review`, `boards`, `agents`, `capture`, `settings`) and `:widget`. Feature modules and the widget depend only on `:core:` modules: the library convention plugin fails the build otherwise, and `test/kanban/mobile/android_project_test.exs` checks it too. Module build files apply the convention plugins in `build-logic/` (`stride.android.application`, `stride.android.library`, `stride.android.compose`, `stride.android.hilt`, `stride.android.roborazzi`, `stride.ktlint`) and name no plugin version.
- **Pin every version exactly.** `gradle/libs.versions.toml` holds every version, with no ranges, `+` or `latest`. The SDK levels and the JDK live in `build-logic/.../StrideAndroid.kt`: min SDK 28, target SDK 37, JDK 17. The app compiles against 37.2, the latest minor release of API 37, because Compose 1.13 needs 37.1 or later. AGP 9 builds Kotlin itself: never apply `org.jetbrains.kotlin.android` and never use kapt; Hilt runs on KSP.
- **Keep screenshots to one tolerance.** Roborazzi records reference images on a Mac with `./gradlew recordRoborazziDebug` into each module's `src/test/screenshots/`, which is committed, and `verifyRoborazziDebug` compares with them. Every test passes `StrideRoborazzi.options` from `core:designsystem`'s test fixtures; the one tolerance is `ROBORAZZI_CHANGE_THRESHOLD` in `StrideAndroid.kt`, never set per test and never above 1%. The JVM tests run Robolectric on SDK 34 (`src/test/resources/robolectric.properties`), because Robolectric needs JDK 21 for SDK 35 and later and the build pins 17; the emulator tests run API 37.
- **Use the Android SDK from `ANDROID_HOME`.** Set `ANDROID_HOME` rather than writing `local.properties`. The hook's Gradle step falls back to the SDK's default folder when a non-login shell leaves `ANDROID_HOME` unset. The Geist fonts sit in `core/designsystem/src/main/res/font/` with their licence in `src/main/assets/licenses/`, byte for byte the iOS files; `test/kanban/mobile/font_parity_test.exs` fails when the two drift.
- **Use the Android Stride hooks.** `./android_dev.sh` at the repository root switches the Stride hooks to the set for this app: before each task commit, `test/android_checks.sh` runs `mix android.lessons`, then `./gradlew ktlintCheck testDebugUnitTest verifyRoborazziDebug` here, then the Elixir tests that read `mobile/`. The emulator tests are in no hook: before you complete a task, run `./gradlew connectedDebugAndroidTest` yourself on the `Pixel_7_API_37` and `Pixel_Tablet_API_37` emulators, and CI runs them on API 37 after the push. The Gradle step needs JDK 17, the version CI pins, and refuses a wrapper whose `gradle-wrapper.properties` has no `distributionSha256Sum`. [docs/hook-time-budget.md](../../docs/hook-time-budget.md) describes it, and `./stride_dev.sh` switches back.
