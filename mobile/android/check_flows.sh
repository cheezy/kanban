#!/usr/bin/env bash
# Fails unless the last emulator run ran each gate flow below and skipped no
# test: Gradle passes a run that left one out. emulator_tests.sh runs it after
# the gate; test/kanban/app_workflows_test.exs holds the list to FlowSuite.
set -u

cd "$(dirname "$0")" || exit 1

results=app/build/outputs/androidTest-results/connected

flows="SignInTest#allowSignsInAndShowsTheApp
ApproveFlowTest#aMatchApprovesTheReviewAndNextOpensTheNextOne
ApproveFlowTest#aFingerThatDoesNotMatchLeavesTheReviewOpen
RequestChangesFlowTest#requestsChangesFromAReview
LargeChangeFlowTest#aLargeChangeIsGuardedOnAPhoneAndApprovedOnATablet
PromoteFlowTest#movesTwoTasksToReady"

ran=$(find "$results" -name 'TEST-*.xml' -exec cat {} + 2>/dev/null)
failed=0

for flow in $flows; do
  testcase=$(grep '<testcase ' <<<"$ran" | grep " name=\"${flow#*#}\"" | grep "[.\"]${flow%#*}\"")
  if [ -z "$testcase" ]; then
    echo "== the gate flow $flow did not run"
    failed=1
  fi
done

if grep -q '<skipped' <<<"$ran"; then
  echo "== a test was skipped, so the gate checked too little"
  failed=1
fi

if [ "$failed" -eq 0 ]; then echo "== every gate flow ran"; fi
exit "$failed"
