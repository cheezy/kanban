#!/usr/bin/env bash
# Runs the checks an Android task needs. The Android hook set (.android_dev.md)
# runs it before each task commit.
#
# First mix android.lessons, which checks the Kotlin and Gradle lines the branch
# adds, and the lines it adds to the Elixir tests of the mobile generators,
# against the stride-android skills' lessons in seconds, so a known mistake
# fails here before Gradle starts.
#
# Then whether the accessibility audit (mobile/android/audit.sh) passed on the
# screens as they are now, which takes about a second to say. The ExUnit test
# that asks the same said so only after a minute of other tests, once the two
# emulators were off again (W2865).
#
# Then the ExUnit tests of the mobile generators (test/kanban/mobile and the
# mix tasks under test/mix/tasks/mobile and test/mix/tasks/android), still before
# Gradle: a stale generator test, such as android_roles_test.exs missing the
# entries of a new style in lib/kanban/mobile/android_roles.ex, fails in seconds
# here instead of minutes in, after Gradle (W2850). The Phoenix step below runs
# them again when it runs them at all.
#
# Then the Gradle checks of android.yml's build job, through the committed
# wrapper in mobile/android: ktlint, Android lint, the JVM unit tests and the
# Roborazzi screenshot check. Nothing ran lint until W2859 found errors two
# earlier tasks had left. assembleDebug is left out, since the unit tests
# compile the app. The emulator tests (connectedDebugAndroidTest) cannot fit in a hook; the
# agent runs them by hand before completing, and CI runs them. When KSP fails on
# a stale incremental snapshot, the script stops the daemon, cleans the whole
# project and runs the checks once more. When Android lint itself crashes, and
# nothing else failed, it runs the checks once more as they are.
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

# Runs the Gradle checks with their output in the log file $1, then prints it.
# assembleDebugAndroidTest builds every module's test APK, as CI's root
# connectedDebugAndroidTest does, so a test manifest that does not merge fails
# here rather than only on CI (run 48552556484). KSP's stale snapshot error
# lists every Gradle transform path it read, so for that error only the
# "What went wrong" lines are printed.
run_gradle_checks() {
  (cd mobile/android && ./gradlew ktlintCheck lintDebug testDebugUnitTest verifyRoborazziDebug assembleDebugAndroidTest --console=plain) >"$1" 2>&1
  status=$?
  if grep -q 'Number of loaded files in snapshots differs' "$1"; then
    sed -n -e "s/^\(Execution failed for task '[^']*'\).*/* What went wrong: \1: Number of loaded files in snapshots differs/p" "$1"
  else
    cat "$1"
  fi
  return "$status"
}

# Whether the Gradle checks in the log file $1 failed on KSP's stale
# incremental snapshot.
stale_ksp_snapshot() {
  grep -q 'Number of loaded files in snapshots differs' "$1"
}

# Whether the Gradle checks in the log file $1 failed only because Android lint
# itself crashed: every task that failed is a lintAnalyze task, and lint says
# the failure is its own. A lint error in the app fails lintDebug instead.
lint_crashed() {
  grep -q 'Unexpected failure during lint analysis' "$1" &&
    ! grep "^Execution failed for task '" "$1" | grep -qv "^Execution failed for task '[^']*:lintAnalyze[^']*'"
}

# Whether the Gradle daemon ran out of heap in the log file $1, as one did that
# had built the release bundle first (W2865); a new daemon passed the same tasks.
heap_exhausted() {
  grep -q 'Java heap space' "$1"
}

echo "== checking the added Kotlin, Gradle and Elixir test lines against the stride-android lessons"
MIX_ENV=test mix android.lessons ||
  { echo "== a line breaks an Android lesson, so the Gradle and Phoenix checks do not run"; exit 1; }

if [ -f mobile/android/audit.sh ]; then
  bash mobile/android/audit.sh --check ||
    { echo "== run mobile/android/audit.sh, then complete the task again; the other checks do not run"; exit 1; }
fi

echo "== running the ExUnit tests of the mobile generators before Gradle"
MIX_ENV=test mix test test/kanban/mobile test/mix/tasks/mobile test/mix/tasks/android ||
  { echo "== a mobile generator test failed, so the Gradle and Phoenix checks do not run"; exit 1; }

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
  # The Gradle checks need JDK 17, the version android.yml pins. A hook's
  # non-login shell can leave JAVA_HOME unset, and the java on its PATH may be
  # a newer JDK, whose locale data draws times differently ("9:14 AM" with a
  # narrow no-break space), so the screenshots recorded on JDK 17 fail (W2845).
  # When it is unset the script looks in the usual folders, the user's own
  # first, for a JDK whose release file says 17, never by its folder's name
  # (corretto-11.0.17 is a JDK 11); $STRIDE_JDK_DIRS replaces that list.
  if [ -z "${JAVA_HOME:-}" ]; then
    jdk_dirs=${STRIDE_JDK_DIRS-"$HOME/Library/Java/JavaVirtualMachines /Library/Java/JavaVirtualMachines /usr/lib/jvm"}
    for dir in $jdk_dirs; do
      for jdk in "$dir"/*/Contents/Home "$dir"/*; do
        if [ -x "$jdk/bin/java" ] && grep -q '^JAVA_VERSION="17[."]' "$jdk/release" 2>/dev/null; then
          export JAVA_HOME="$jdk"
          echo "== JAVA_HOME is not set; using the JDK 17 in $jdk"
          break 2
        fi
      done
    done
    [ -n "${JAVA_HOME:-}" ] ||
      { echo "== set JAVA_HOME to a JDK 17, the version android.yml pins; it is not set and no JDK 17 is in $jdk_dirs"; exit 1; }
  fi
  echo "== running the Gradle checks in mobile/android"
  gradle_log=$(mktemp "${TMPDIR:-/tmp}/android-gradle.XXXXXX") ||
    { echo "== could not create a log file for the Gradle checks"; exit 1; }
  run_gradle_checks "$gradle_log"
  gradle_status=$?
  # KSP's incremental snapshot can go stale ("Number of loaded files in
  # snapshots differs"), and a plain rerun fails the same way: stop the daemon,
  # clean the whole project, then run the checks once more. Cleaning only the
  # failing modules moved the stale snapshot to the next module three times in
  # W2843, and a daemon that kept it failed the rerun in W2838, W2840 and W2841.
  if [ "$gradle_status" -ne 0 ] && stale_ksp_snapshot "$gradle_log"; then
    echo "== KSP's snapshot is stale; stopping the Gradle daemon, cleaning the whole project, then running the Gradle checks once more"
    (cd mobile/android && ./gradlew --stop --console=plain) ||
      echo "== the Gradle daemon did not stop; cleaning anyway"
    (cd mobile/android && ./gradlew clean --console=plain) ||
      { rm -f "$gradle_log"; echo "== the clean failed, so the Phoenix checks and the task commit do not run"; exit 1; }
    run_gradle_checks "$gradle_log"
    gradle_status=$?
  # Android lint crashed on two test files of a branch it passed on the next
  # run (W2860), which here would fail a task commit whose code is right.
  elif [ "$gradle_status" -ne 0 ] && lint_crashed "$gradle_log"; then
    echo "== Android lint itself crashed; running the Gradle checks once more"
    run_gradle_checks "$gradle_log"
    gradle_status=$?
  elif [ "$gradle_status" -ne 0 ] && heap_exhausted "$gradle_log"; then
    echo "== Gradle ran out of heap; stopping its daemon, then running the Gradle checks once more"
    (cd mobile/android && ./gradlew --stop --console=plain) ||
      echo "== the Gradle daemon did not stop; running the checks anyway"
    run_gradle_checks "$gradle_log"
    gradle_status=$?
  fi
  rm -f "$gradle_log"
  [ "$gradle_status" -eq 0 ] ||
    { echo "== a Gradle check failed, so the Phoenix checks and the task commit do not run"; exit 1; }
else
  echo "== mobile/android/settings.gradle.kts does not exist yet, so the Gradle checks are skipped"
fi

exec bash test/ios_elixir_checks.sh
