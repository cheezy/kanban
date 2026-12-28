# Stride Android: the build

What the Gradle build is, where each setting lives, and why. Read before
changing a build file or adding a dependency.

## Layout

```text
mobile/android/
├── settings.gradle.kts       13 modules, FAIL_ON_PROJECT_REPOS, includeBuild("build-logic")
├── build.gradle.kts          root: ktlint over every module and build-logic
├── gradle.properties         configuration cache, build cache, nonTransitiveRClass,
│                             testFixtures Kotlin support, Roborazzi naming
├── gradle/libs.versions.toml every version, exact
├── gradle/wrapper/           Gradle 9.9.3, pinned by distributionSha256Sum
├── build-logic/convention/   the convention plugins and StrideAndroid.kt
├── app/                      com.stridelikeaboss.app, Hilt application, MainActivity
├── core/{network,auth,data,designsystem,push}/
├── feature/{now,review,boards,agents,capture,settings}/
└── widget/                   the home screen widget: Glance and WorkManager (W2858)
```

## The convention plugins

| Id | What it does |
|---|---|
| `stride.android.application` | the app: SDK levels, JDK, lint; builds the merged release manifest and names it to the app's JVM tests as `stride.releaseManifest` (`ReleaseManifest.kt`, W2966), so `testDebugUnitTest` also checks what a release build registers |
| `stride.android.library` | every other module: SDK levels, JDK, lint, the shared JVM test libraries (JUnit, `kotlinx-coroutines-test` and Turbine, through `addUnitTestLibraries` in `StrideAndroid.kt`, W2828), and the core-only dependency guard for features and the widget |
| `stride.android.compose` | the Compose compiler plugin and the Compose BOM |
| `stride.android.hilt` | Hilt on KSP, with `kotlin-metadata-jvm` on the KSP classpath |
| `stride.android.roborazzi` | Roborazzi and Robolectric for JVM screenshot tests; hands the one tolerance to the test JVM as `stride.roborazzi.changeThreshold` |
| `stride.android.openapi` | core:network only (W2826): the kotlinx.serialization compiler plugin, kotlinx-serialization-json and OkHttp, and one openapi-generator `GenerateTask` per variant that turns the module's `openapi.json` into the Kotlin client under `build/generated/kotlin/`, added to the variant's Kotlin sources (`StrideApiClient.kt` holds the options) |
| `stride.android.room` | core:data only (W2834): KSP and Room's Gradle plugin, the Room runtime and the Room compiler on KSP, and the schema exported to the module's `schemas/`, which is committed. Room is pinned at 2.8.5, the latest stable 2.x: Room 3 is the `androidx.room3` artifact line, which drops `SupportSQLiteDatabase`, the API the cache's scrub uses |
| `stride.ktlint` | ktlint 1.8.0, excluding generated sources under `build/` |

A module's `build.gradle.kts` applies these by id, with no version, and adds
only its own dependencies from `libs`. A setting two modules share belongs in
a convention plugin or `StrideAndroid.kt`, not in the modules.

## StrideAndroid.kt

`build-logic/convention/src/main/kotlin/com/stridelikeaboss/buildlogic/StrideAndroid.kt`
holds:

- `MIN_SDK = 28`, `COMPILE_SDK = 37`, `COMPILE_SDK_MINOR = 2`, `TARGET_SDK = 37`;
- `JDK = JavaVersion.VERSION_17`, the version CI pins;
- `ROBORAZZI_CHANGE_THRESHOLD = 0f`, at most `ROBORAZZI_MAX_CHANGE_THRESHOLD = 0.01f`;
- `TEST_INSTRUMENTATION_RUNNER`, AndroidX's `AndroidJUnitRunner`, which
  `configureStrideAndroid` sets for the application and every library, so a
  module's first `src/androidTest` needs no build-file line (moved there from
  `app/build.gradle.kts` in W2827);
- lint: `abortOnError`, `checkDependencies`, and the "newer version available"
  checks disabled, since every version is pinned on purpose;
- `enforceCoreOnlyDependencies()`: a feature or the widget that depends on a
  project outside `:core:` fails the build.

`test/kanban/mobile/android_project_test.exs` reads these values, so a change
here shows up there.

## Decisions

- **AGP 9 builds Kotlin.** Never apply `org.jetbrains.kotlin.android`; the
  Compose compiler plugin is the only Kotlin plugin a module adds. No kapt:
  Hilt and every processor run on KSP.
- **compileSdk 37.2, target 37.** Compose 1.13's AAR metadata needs 37.1 or
  later.
- **JDK 17.** CI pins 17. Robolectric needs 21 for SDK 35 and later, so the JVM
  tests run SDK 34. Moving to JDK 21 is one decision across `StrideAndroid.kt`,
  android.yml's `JAVA_VERSION`, `robolectric.properties` and the docs, never a
  per-module change.
- **Dagger and Kotlin metadata.** Dagger 2.61 reads Kotlin metadata up to 2.4;
  `kotlin-metadata-jvm` at the Kotlin version sits on the KSP classpath until
  Dagger catches up. Drop it then, and say so in the catalog comment.
- **No dynamic colour.** The app uses Stride's colours from the tokens.
- **Fonts.** Geist and Geist Mono variable fonts in
  `core/designsystem/src/main/res/font/`, byte for byte the iOS files, lower
  case names; the OFL licence in `src/main/assets/licenses/`.
- **Permissions.** The app's own manifest asks for INTERNET and
  ACCESS_NETWORK_STATE only, until a task needs another;
  `android_project_test.exs` pins that list. androidx.biometric merges
  USE_BIOMETRIC and USE_FINGERPRINT into the built app, core:push merges
  POST_NOTIFICATIONS and RECEIVE_BOOT_COMPLETED (`PushDeletionJob`, W2857), and
  Firebase its own RECEIVE and WAKE_LOCK; `ReleaseManifestTest` pins the merged
  release list (W2829, W2854).
- **Firebase (W2854).** No google-services plugin or file: `StrideFirebase.kt`
  gives each build type its project from Gradle properties or the environment,
  and `StrideApplication` starts Firebase from them
  (`docs/android-push-registration.md`).
- **The release build (W2865).** `StrideRelease.kt` signs it with the upload key
  and lets Gradle Play Publisher upload it, from environment variables alone; a
  build given none of them is unsigned and uploads nothing. R8 and resource
  shrinking are on, with `app/proguard-rules.pro`; a library that reads types by
  reflection may need a rule there, which only a run of a minified build shows
  (`docs/android-release.md`).
- **No backup.** `android:allowBackup="false"`, so the tokens the app stores
  never reach a backup. Keep it off. It does not stop a device-to-device
  transfer on Android 12 and later, so `res/xml/data_extraction_rules.xml`
  (12 and later) and `res/xml/backup_rules.xml` (9 to 11) also exclude
  `files/auth/`, `TokenStore.FOLDER`, and `files/push/`, `PushStore.FOLDER`; `BackupRulesTest` and
  `ReleaseManifestTest` guard both (W2827).
- **The generated client (W2826).** openapi-generator 7.28's `kotlin`
  generator, `jvm-okhttp4` with kotlinx.serialization, reads
  `core/network/openapi.json`, which `mix mobile.api` derives through
  `Kanban.Mobile.KotlinContract`, never `mobile/shared/openapi.json`: the whole
  contract has operations outside the app whose schemas do not compile as
  Kotlin (an `additionalProperties: true` object extends `HashMap`, a
  several-type schema becomes an empty class). The generator writes no source
  into the tree. The task class is used directly, so `org.openapi.generator`
  is never applied and adds no `openApiGenerate` task. The generated APIs are
  blocking calls that take an `xStrideApp` argument; `StrideApi` is the
  module's suspend interface over them, and its real implementation (W2828)
  adds the header through an interceptor. A generated enum falls back to
  `unknown_default_open_api` for a value it does not know.
- **Fixtures in debug only.** core:network's debug variant adds
  `mobile/shared/fixtures` as Java resources (`addStaticSourceDirectory`) and
  holds `FixtureStrideApi` and `SharedFixtures` in `src/debug`, so previews and
  JVM tests in any module can read them and a release AAR carries neither;
  check with `unzip -l` on `build/outputs/aar/network-release.aar`'s
  `classes.jar` after `:core:network:assembleRelease`.
- **Network security.** Release allows HTTPS only; debug allows cleartext to
  `localhost`, `10.0.2.2` (the emulator's host) and `127.0.0.1` only.

## Adding a dependency

1. Find the latest stable release (not alpha, beta or rc) and check it works
   with the pinned AGP, Kotlin and Compose BOM.
2. Add it to `libs.versions.toml` with an exact version; a Compose library
   from the BOM takes no version.
3. Add it in the module (or the convention plugin, when several modules need
   it), never with a version in the module.
4. Run the build and the hook's Gradle step; run lint once
   (`./gradlew lintDebug`).
5. A library that writes files, opens a database or keeps preferences at
   startup breaks `SmokeTest`'s "nothing stored" check on purpose: decide
   whether it should.

## Upgrading a pin

Upgrade one family at a time (AGP, Kotlin and KSP together; the Compose BOM;
Hilt) and run the whole Gradle step, the emulator tests and a Roborazzi verify
after each: a Compose upgrade can move pixels.
