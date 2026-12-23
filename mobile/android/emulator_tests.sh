#!/usr/bin/env bash
# Runs android.yml's emulator tests, and fails a run that tested nothing:
# Gradle passes one whose app never installed. docs/android-ci.md.
#
#   ./emulator_tests.sh gate <Gradle arguments>   the flows check_flows.sh lists
#   ./emulator_tests.sh full <Gradle arguments>   every module with emulator tests
set -u

cd "$(dirname "$0")" || exit 1

suite=${1:-}
case "$suite" in
  gate | full) shift ;;
  *)
    echo "usage: ./emulator_tests.sh gate|full <Gradle arguments>"
    exit 64
    ;;
esac

# An earlier run's results would answer for this one.
find . -type d -path '*/build/outputs/androidTest-results' -prune -exec rm -rf {} +

./gradlew "$@"
failed=$?

if [ "$suite" = gate ]; then
  ./check_flows.sh || failed=1
else
  modules=$(find . -path '*/src/androidTest/*Test.kt' | sed 's|/src/androidTest/.*||' | sort -u)
  if [ -z "$modules" ]; then
    echo "== no module has emulator tests"
    failed=1
  fi
  for module in $modules; do
    if ! grep -rqs --include='TEST-*.xml' '<testcase ' "$module/build/outputs/androidTest-results"; then
      echo "== no emulator test ran in ${module#./}"
      failed=1
    fi
  done
fi

exit "$failed"
