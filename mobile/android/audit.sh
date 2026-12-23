#!/usr/bin/env bash
# The accessibility audit, a local gate: docs/android-accessibility.md.
#
#   ./audit.sh          audits every screen on both emulators and records it
#   ./audit.sh --all    the audit, then every module's other emulator tests
#   ./audit.sh --check  passes when the audit of these very screens is recorded
#                       for both emulators, or the branch changed none of them
#
# Both emulators must be running; it starts and stops none. --check runs in
# test/kanban/mobile/android_audit_gate_test.exs, so in every Android after_doing.
set -u

cd "$(dirname "$0")" || exit 1

avds="Pixel_7_API_37 Pixel_Tablet_API_37"
audit=com.stridelikeaboss.app.AccessibilityAuditTest,com.stridelikeaboss.app.AccessibilityCoverageTest
results=app/build/outputs/androidTest-results/connected
record="$(git rev-parse --show-toplevel)/.stride/.android-audit.record"
adb="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"
# What the audited screens draw, how they are built, and what the audit does to them.
screens=(app/src/main app/src/debug app/src/androidTest app/build.gradle.kts feature/*/src/main
  feature/*/build.gradle.kts core/designsystem/src/main core/designsystem/src/testFixtures
  core/designsystem/build.gradle.kts core/data/src/main core/network/src/debug ../shared/fixtures
  build-logic/convention/src/main gradle/libs.versions.toml)

# One digest of the contents, so a commit or a rebase that changes none keeps it.
digest() {
  git ls-files --cached --others --exclude-standard -- "${screens[@]}" | LC_ALL=C sort -u |
    while IFS= read -r file; do
      if [ -f "$file" ]; then printf '%s\0' "$file"; fi
    done | xargs -0 shasum -a 256 | shasum -a 256 | cut -d' ' -f1
}

screens_changed() {
  base=$(git merge-base main HEAD 2>/dev/null) || return 0
  ! git diff --quiet "$base" -- "${screens[@]}" ||
    [ -n "$(git ls-files --others --exclude-standard -- "${screens[@]}")" ]
}

# The serial of the running emulator of AVD $1.
serial_of() {
  for serial in $("$adb" devices | sed -n 's/^\(emulator-[0-9]*\)[[:space:]]*device$/\1/p'); do
    if [ "$("$adb" -s "$serial" emu avd name 2>/dev/null | head -1 | tr -d '\r')" = "$1" ]; then
      echo "$serial"
      return 0
    fi
  done
  return 1
}

# The sum of attribute $1 over the result files.
total() {
  find "$results" -name 'TEST-*.xml' -exec grep -h '<testsuite ' {} + 2>/dev/null |
    sed -n "s/.* $1=\"\([0-9]*\)\".*/\1/p" | awk '{ sum += $1 } END { print sum + 0 }'
}

audit_on() {
  rm -rf "$results"
  ANDROID_SERIAL="$2" ./gradlew :app:connectedDebugAndroidTest \
    "-Pandroid.testInstrumentationRunnerArguments.class=$audit" --console=plain ||
    { echo "== the accessibility audit failed on $1"; return 1; }
  passed=$(total tests)
  if [ "$passed" -eq 0 ] || [ "$(total skipped)" -ne 0 ]; then
    echo "== the accessibility audit ran $passed tests on $1 and skipped $(total skipped), so it checked too little"
    return 1
  fi
  if [ "$(digest)" != "$audited" ]; then
    echo "== a screen changed while the audit ran on $1, so it is not recorded"
    return 1
  fi
  mkdir -p "$(dirname "$record")"
  echo "$audited $1 $passed $(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$record"
  echo "== the accessibility audit passed $passed tests on $1"
}

other_tests_on() {
  tasks=()
  for module in app core/* feature/* widget; do
    if [ -d "$module/src/androidTest/kotlin" ]; then
      tasks+=(":$(echo "$module" | tr / :):connectedDebugAndroidTest")
    fi
  done
  ANDROID_SERIAL="$2" ./gradlew "${tasks[@]}" \
    -Pandroid.testInstrumentationRunnerArguments.notAnnotation=com.stridelikeaboss.app.LocalGate \
    -Pandroid.testInstrumentationRunnerArguments.notClass=com.stridelikeaboss.app.FlowSuite --console=plain ||
    { echo "== an emulator test failed on $1"; return 1; }
}

audited=$(digest)

if [ "${1:-}" = --check ]; then
  screens_changed || { echo "== the branch changes no Android screen"; exit 0; }
  for avd in $avds; do
    grep -q "^$audited $avd " "$record" 2>/dev/null ||
      { echo "== the screens changed since the last accessibility audit on $avd: run mobile/android/audit.sh"; exit 1; }
  done
  echo "== the accessibility audit passed on both emulators"
  exit 0
fi

for avd in $avds; do
  serial=$(serial_of "$avd") || { echo "== start the $avd emulator first"; exit 1; }
  audit_on "$avd" "$serial" || exit 1
  if [ "${1:-}" = --all ]; then other_tests_on "$avd" "$serial" || exit 1; fi
done
