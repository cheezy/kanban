#!/usr/bin/env bash
# Runs the checks an Android task needs. The Android hook set (.android_dev.md)
# runs it before each task commit.
#
# First mix android.lessons, which checks the Kotlin and Gradle lines the branch
# adds against the stride-android skills' lessons in seconds, so a known mistake
# fails here before Gradle starts.
#
# Then the Gradle checks of android.yml's build job, through the committed
# wrapper in mobile/android: ktlint, the JVM unit tests and the Roborazzi
# screenshot check. assembleDebug is left out, since the unit tests compile the
# app. The emulator tests (connectedDebugAndroidTest) cannot fit in a hook; the
# agent runs them by hand before completing, and CI runs them.
#
# Until W2825 adds the Gradle project, mobile/android/settings.gradle.kts does
# not exist and the Gradle step is skipped, the guard android.yml uses. Once it
# exists, a missing ./gradlew fails the hook rather than reaching for a gradle
# on the PATH, and so does a wrapper without distributionSha256Sum, which would
# run whatever Gradle distribution it downloads unchecked.
#
# Then the Phoenix checks, through test/ios_elixir_checks.sh: a change to
# mobile/ (mobile/android/ included) and the app workflows runs the ExUnit tests
# that read them, and any other change runs the whole suite and the static
# gates.
set -u

cd "$(dirname "$0")/.." || exit 1

echo "== checking the added Kotlin and Gradle lines against the stride-android lessons"
MIX_ENV=test mix android.lessons ||
  { echo "== a line breaks an Android lesson, so the Gradle and Phoenix checks do not run"; exit 1; }

if [ -f mobile/android/settings.gradle.kts ]; then
  [ -x mobile/android/gradlew ] ||
    { echo "== mobile/android/gradlew, the committed Gradle wrapper, is missing or not executable"; exit 1; }
  grep -q '^distributionSha256Sum=' mobile/android/gradle/wrapper/gradle-wrapper.properties 2>/dev/null ||
    { echo "== set distributionSha256Sum in mobile/android/gradle/wrapper/gradle-wrapper.properties, so the wrapper checks the Gradle it downloads"; exit 1; }
  # The Android Gradle Plugin finds the SDK through ANDROID_HOME. A hook runs a
  # non-login shell, which does not read the login profile that usually exports
  # it, so when it is unset the script looks in the SDK's default folder: Android
  # Studio's on macOS, then on Linux. It never writes local.properties.
  if [ -z "${ANDROID_HOME:-}" ] && [ -z "${ANDROID_SDK_ROOT:-}" ]; then
    for sdk in "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
      if [ -d "$sdk" ]; then
        export ANDROID_HOME="$sdk"
        echo "== ANDROID_HOME is not set; using the Android SDK in $sdk"
        break
      fi
    done
    [ -n "${ANDROID_HOME:-}" ] ||
      { echo "== set ANDROID_HOME to the Android SDK folder; it is not set and the SDK is not in ~/Library/Android/sdk or ~/Android/Sdk"; exit 1; }
  fi
  echo "== running the Gradle checks in mobile/android"
  (cd mobile/android && ./gradlew ktlintCheck testDebugUnitTest verifyRoborazziDebug --console=plain) ||
    { echo "== a Gradle check failed, so the Phoenix checks and the task commit do not run"; exit 1; }
else
  echo "== mobile/android/settings.gradle.kts does not exist yet, so the Gradle checks are skipped"
fi

exec bash test/ios_elixir_checks.sh
