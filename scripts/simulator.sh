#!/bin/zsh
# Run a command with the agents' simulator to itself: one user at a time, across every checkout on this Mac.
# Checkouts (git worktrees) share the simulator, and two users at once break each other's tests: installing the app
# or the UI test runner ends the other's copy, a unit-test run's host app takes the screen from a UI test, and
# xcodebuild shuts down a simulator it booted when its own run ends. A second user waits here until the first is done.
# The command gets the simulator in SIMULATOR_NAME and SIMULATOR_UDID. BLYG_SIMULATOR names another simulator,
# which takes turns of its own. `scripts/simulator.sh --id` prints the id without taking a turn: xcodebuild's
# `name=` destination means the newest iOS installed, so it misses a simulator on an older one.
set -euo pipefail
zmodload zsh/system
(( $# )) || { print -u2 "Usage: scripts/simulator.sh <command> [arguments], or scripts/simulator.sh --id"; exit 2; }
NAME=${BLYG_SIMULATOR:-Blyglet-agent}
UDIDS=(${(f)"$(xcrun simctl list devices available -j | python3 -I -c 'import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    print(*(d["udid"] for d in devices if d["name"] == sys.argv[1]), sep="\n")' "$NAME")"})
case ${#UDIDS} in
  0) print -u2 "No simulator named $NAME. Make it with: xcrun simctl create $NAME \"iPhone 18 Pro\""; exit 1 ;;
  1) ;;
  *) print -u2 "${#UDIDS} simulators are named $NAME, so it isn't clear whose turn is whose. Keep one."; exit 1 ;;
esac
[[ $1 == --id ]] && { print $UDIDS[1]; exit 0; }
TURNS=$HOME/Library/Caches/blyg-ios/simulator-turns
mkdir -p $TURNS
LOCK=$TURNS/$UDIDS[1].lock
: >>$LOCK
# An fcntl lock belongs to a process and ends with it, however it ends. -e keeps it through the exec below,
# so it's held by the command itself for exactly as long as the command runs.
if ! zsystem flock -t 0 -e $LOCK 2>/dev/null; then
  print -u2 "Waiting for $NAME, in use by: $(cat $LOCK.holder 2>/dev/null || print unknown)"
  zsystem flock -e $LOCK
  print -u2 "$NAME is free now."
fi
print -r -- "$PWD (pid $$, since $(date '+%Y-%m-%d %H:%M:%S')): $*" >$LOCK.holder
export SIMULATOR_NAME=$NAME SIMULATOR_UDID=$UDIDS[1]
exec "$@"
