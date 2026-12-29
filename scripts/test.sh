#!/bin/zsh
# Build, then run the unit and UI tests on the agents' simulator once it's free (scripts/simulator.sh takes turns).
# Options go to xcodebuild's test step, e.g. -only-testing:BlygUITests/BlygUITests or -test-iterations 10.
# The build runs before the wait, so only the test step holds the simulator. Log: DerivedData.noindex/test.log,
# or the file named by TEST_LOG.
# scripts/test.sh --rest runs only the tests that haven't passed yet in that log (failed, crashed or never reached) and adds
# to it, so a fix is checked in seconds. What passed before the fix isn't run again: finish with a full run before a push.
set -euo pipefail
cd "${0:A:h}/.."
OUT=DerivedData.noindex
export TEST_LOG=${TEST_LOG:-$OUT/test.log}
mkdir -p $OUT ${TEST_LOG:h}
if [[ ${1:-} == --rest ]]; then
  shift
  [[ -s $TEST_LOG ]] || { print -u2 "No earlier run in $TEST_LOG. Run scripts/test.sh first."; exit 1; }
  left=$(scripts/tests-left.py $TEST_LOG)  # on its own line, so a failure here stops the script instead of reading as none left
  LEFT=(${(f)left})
  (( ${#LEFT} )) || { print "Every test has passed in $TEST_LOG."; exit 0; }
  print "Left to pass:"; print -l -- ${LEFT#-only-testing:}
  set -- $LEFT "$@"
else
  : >$TEST_LOG
fi
START=$(( $(wc -l <$TEST_LOG) + 1 ))
UDID=$(scripts/simulator.sh --id)
print "Building for testing (log: $TEST_LOG)"
xcodebuild -scheme Blyg -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath $OUT build-for-testing >>$TEST_LOG 2>&1 || {
  tail -n +$START $TEST_LOG | grep -E 'error:' | sort -u | head -20 || true; print -u2 "Build failed. Log: $TEST_LOG"; exit 1; }
result=0
scripts/simulator.sh zsh -c 'print "Testing on $SIMULATOR_NAME"
  exec xcodebuild -scheme Blyg -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
    -derivedDataPath DerivedData.noindex test-without-building "$@" >>$TEST_LOG 2>&1' test "$@" || result=$?
tail -n +$START $TEST_LOG | sed -n '/^Failing tests:/,/^$/p'
tail -n +$START $TEST_LOG | grep -E '^\*\* TEST' | tail -1 || print -u2 "No test result. Log: $TEST_LOG"
exit $result
