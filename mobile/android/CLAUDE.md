# Stride for Android

The rules in [../CLAUDE.md](../CLAUDE.md) apply here too. This file adds the
Android ones. Section 13 of
[docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md](../../docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
has the platform choices behind them.

- **Support both themes.** Use the generated Compose colour scheme and typography, with no dynamic colour, and check every screen in light and dark before you finish.
- **Ship all seven locales.** Show every string through the `strings.xml` files generated from the `mobile` gettext domain, in de, en, es, fr, ja, pt and zh. Never put a user-visible literal in Kotlin. Check layouts at 200% font scale in German, where labels run longest.
- **Label everything for accessibility.** Give every control a TalkBack content description, support font scaling to 200%, keep touch targets at least 48 dp, and run the Accessibility Test Framework checks in the UI tests.
- **Keep business logic out of views.** Composables render `StateFlow` state from view models and send events back. Networking, auth, data and push belong in the `core` modules, and view models are tested against `mobile/shared/fixtures/`.
- **Regenerate after changing a source.** After the API contract changes, run `mix mobile.api` to check it and refresh `mobile/shared/openapi.json`, which the app build will turn into the Kotlin client with the Gradle OpenAPI plugin; after the tokens or strings change, run `mix mobile.tokens` or `mix mobile.strings`. Never edit generated files by hand.
- **Never commit build output or machine paths.** `build/`, `.gradle/` and `local.properties` are ignored.
- **Never commit signing material.** Keystores (`.jks`, `.keystore`) stay out of the repository.
- **Keep the names CI uses.** [android.yml](../../.github/workflows/android.yml) runs `assembleDebug`, `ktlintCheck`, `testDebugUnitTest`, `verifyRoborazziDebug` and, on an emulator, `connectedDebugAndroidTest` through the committed Gradle wrapper. Pin the Android Gradle Plugin in `gradle/libs.versions.toml` as `agp = "X.Y.Z"`, an exact version: the build job fails without it. The JDK and the emulator image are pinned in the workflow's `env` block; change them there.
- **Use the Android Stride hooks.** `./android_dev.sh` at the repository root switches the Stride hooks to the set for this app: before each task commit, `test/android_checks.sh` runs `./gradlew ktlintCheck testDebugUnitTest verifyRoborazziDebug` here (skipped until `settings.gradle.kts` exists), then the Elixir tests that read `mobile/`. The emulator tests are in no hook: before you complete a task, run `./gradlew connectedDebugAndroidTest` yourself on the `Pixel_7_API_35` and `Pixel_Tablet_API_35` emulators (or their API 37 successors), and CI runs them after the push. The Gradle step needs JDK 17, the version CI pins, and refuses a wrapper whose `gradle-wrapper.properties` has no `distributionSha256Sum`. [docs/hook-time-budget.md](../../docs/hook-time-budget.md) describes it, and `./stride_dev.sh` switches back.
