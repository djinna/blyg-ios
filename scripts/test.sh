#!/bin/zsh
# Build, then run the unit and UI tests on the agents' simulator once it's free (scripts/simulator.sh takes turns).
# Options go to xcodebuild's test step, e.g. -only-testing:BlygUITests/BlygUITests or -test-iterations 10.
# The build runs before the wait, so only the test step holds the simulator. Log: DerivedData.noindex/test.log,
# or the file named by TEST_LOG.
set -euo pipefail
cd "${0:A:h}/.."
OUT=DerivedData.noindex
export TEST_LOG=${TEST_LOG:-$OUT/test.log}
mkdir -p $OUT ${TEST_LOG:h}; : >$TEST_LOG
UDID=$(scripts/simulator.sh --id)
print "Building for testing (log: $TEST_LOG)"
xcodebuild -scheme Blyg -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath $OUT build-for-testing >>$TEST_LOG 2>&1 || {
  grep -E 'error:' $TEST_LOG | sort -u | head -20 || true; print -u2 "Build failed. Log: $TEST_LOG"; exit 1; }
status=0
scripts/simulator.sh zsh -c 'print "Testing on $SIMULATOR_NAME"
  exec xcodebuild -scheme Blyg -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
    -derivedDataPath DerivedData.noindex test-without-building "$@" >>$TEST_LOG 2>&1' test "$@" || status=$?
sed -n '/^Failing tests:/,/^$/p' $TEST_LOG
grep -E '^\*\* TEST' $TEST_LOG | tail -1 || print -u2 "No test result. Log: $TEST_LOG"
exit $status
