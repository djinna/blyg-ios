#!/bin/zsh
# The whole suite on several simulators at once: build, then the unit tests, then the UI tests divided evenly.
# Usage: scripts/test-parallel.sh [simulators, 1 to 4; 3 by default]   Log: DerivedData.noindex/test.log, as scripts/test.sh writes it.
# The simulators are Blyglet-agent, Blyglet-agent-2 and so on; a missing one is made. Each takes turns of its own
# (scripts/simulator.sh), so a run here waits for another checkout's. They start one after another, because several
# starting at once take the whole Mac (BUILD.md Lessons). At most three work at once on this Mac, every app's counted;
# scripts/simulator.sh sees to that, so when others are testing the parts here wait and the run takes longer.
# Four is a trial: it uses a fourth shared turn that nothing else takes.
# A simulator this script started is shut down when its part is done; one that was already running is left running.
set -euo pipefail
cd "${0:A:h}/.."
COUNT=${1:-3} OUT=DerivedData.noindex LOG=DerivedData.noindex/test.log
[[ $COUNT == [1-4] ]] || { print -u2 "Usage: scripts/test-parallel.sh [simulators, 1 to 4]"; exit 2; }
(( COUNT < 4 )) || export SIMULATORS_AT_ONCE=4
mkdir -p $OUT
parts=$(scripts/test-parts.py $COUNT $LOG)  # reads the last run's times, so before the log is replaced
PARTS=(${(f)parts})
NAMES=(Blyglet-agent Blyglet-agent-2 Blyglet-agent-3 Blyglet-agent-4)
RUNTIME=$(xcrun simctl list devices available -j | python3 -I -c 'import json, sys
print(next((r for r, ds in json.load(sys.stdin)["devices"].items() for d in ds if d["name"] == "Blyglet-agent"), ""))')
[[ -n $RUNTIME ]] || { print -u2 "No simulator named Blyglet-agent. Make it with: xcrun simctl create Blyglet-agent \"iPhone 18 Pro\""; exit 1; }
# Read once, not piped to `grep -q`: that can end simctl early, which pipefail would take for a missing simulator.
existing=$(xcrun simctl list devices available)
for name in $NAMES[1,$COUNT]; do
  [[ $existing == *"    $name ("* ]] && continue
  print "Making $name"
  id=$(xcrun simctl create $name "iPhone 18 Pro" $RUNTIME)
  # A newly made simulator can say it's in dark mode and stay light until it has been restarted once (BUILD.md Lessons).
  xcrun simctl bootstatus $id -b >/dev/null; xcrun simctl shutdown $id
done

print "Building for testing (log: $LOG)"
xcodebuild -scheme Blyg -destination "platform=iOS Simulator,id=$(scripts/simulator.sh --id)" \
  -derivedDataPath $OUT build-for-testing >$LOG 2>&1 || {
  grep -E 'error:' $LOG | sort -u | head -20 || true; print -u2 "Build failed. Log: $LOG"; exit 1; }

start() {  # start <simulator>: start it if it's off, and remember that it was
  local was
  was=$(BLYG_SIMULATOR=$1 scripts/simulator.sh zsh -c '
    booted=$(xcrun simctl list devices booted)
    [[ $booted == *$SIMULATOR_UDID* ]] || print off
    xcrun simctl bootstatus $SIMULATOR_UDID -b >/dev/null')
  [[ $was != off ]] || STARTED+=($1)
}
run() {  # run <simulator> <log> <leave|stop> <options…>; stop shuts the simulator down afterwards if it was started here
  local simulator=$1 log=$2 after=$3; shift 3
  (( ${STARTED[(Ie)$simulator]} )) || after=leave
  # Shut down before the turn ends, so another session's test can't be using it. The trap passes on a stop, so that
  # xcodebuild never carries on without the turn.
  BLYG_SIMULATOR=$simulator scripts/simulator.sh zsh -c 'log=$1 after=$2; shift 2
    xcrun simctl bootstatus $SIMULATOR_UDID -b >/dev/null
    xcodebuild -scheme Blyg -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
      -derivedDataPath DerivedData.noindex test-without-building "$@" >$log 2>&1 &
    trap "kill $! 2>/dev/null" INT TERM HUP
    wait $!; result=$?
    while kill -0 $! 2>/dev/null; do sleep 0.2; done
    [[ $after != stop ]] || xcrun simctl shutdown $SIMULATOR_UDID || true
    exit $result' run $log $after "$@"
}
STARTED=()
result=0 LOGS=($OUT/test-unit.log)
print "Unit tests"
start $NAMES[1]
run $NAMES[1] $LOGS[1] leave -only-testing:BlygTests || result=$?
print "UI tests on $COUNT simulators"
JOBS=()
for n in {1..$COUNT}; do
  (( n == 1 )) || start $NAMES[n]  # started here, one after another; `run` finds it ready
  LOGS+=($OUT/test-part$n.log)
  run $NAMES[n] $LOGS[-1] stop ${=PARTS[n]} & JOBS+=($!)
done
for job in $JOBS; do wait $job || result=$?; done
cat $LOGS >>$LOG
sed -n '/^Failing tests:/,/^$/p' $LOG
grep -E '^. Test run with' $LOG || true
passed=$(grep -cE "^Test Case .* passed \(" $LOG || true) failed=$(grep -cE "^Test Case .* failed \(" $LOG || true)
skipped=$(grep -cE "^Test Case .* skipped \(" $LOG || true)
expected=$(( ${#${=PARTS}} ))
print "UI tests: $passed passed, $failed failed, $skipped skipped, of $expected"
(( passed + failed + skipped >= expected )) || { print -u2 "Some UI tests never ran. Log: $LOG"; (( result )) || result=1; }
(( result )) && print "** TESTS FAILED **" || print "** TESTS PASSED **"
exit $result
