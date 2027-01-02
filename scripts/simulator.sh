#!/bin/zsh
# Run a command with the agents' simulator to itself: one user at a time, across every checkout on this Mac.
# Checkouts (git worktrees) share the simulator, and two users at once break each other's tests: installing the app
# or the UI test runner ends the other's copy, a unit-test run's host app takes the screen from a UI test, and
# xcodebuild shuts down a simulator it booted when its own run ends. A second user waits here until the first is done.
# The command gets the simulator in SIMULATOR_NAME and SIMULATOR_UDID. BLYG_SIMULATOR names another simulator,
# which takes turns of its own; at most three simulators work at once on this Mac. `scripts/simulator.sh --id` prints the id without taking a turn: xcodebuild's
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
print -r -- "$PWD (pid $$, since $(date '+%Y-%m-%d %H:%M:%S'))" >$LOCK.holder
# Then one of the Mac's three turns, shared by every app's sessions (Daymine's scripts use the same files), so at most
# three simulators work at once. Always after the simulator's own turn: whoever holds one of the three is never waiting
# for a simulator, so two sessions can't end up waiting for each other. Don't call this script from inside its command.
SLOTS=$HOME/Library/Caches/agent-simulators
mkdir -p $SLOTS
for n in 1 2 3; do : >>$SLOTS/slot-$n.lock; done
slot= waiting=
while true; do
  for n in 1 2 3; do zsystem flock -t 0 -e $SLOTS/slot-$n.lock 2>/dev/null && { slot=$n; break; }; done
  [[ -n $slot ]] && break
  [[ -n $waiting ]] || { print -u2 "Waiting: three simulators are already in use on this Mac."; waiting=1; }
  sleep 2
done
[[ -z $waiting ]] || print -u2 "One of the Mac's three turns is free now."
# A simulator's clock wallpapers sometimes lose their name files. PosterBoard, its wallpaper app, then crashes every time
# it starts, and macOS can show "PosterBoard quit unexpectedly" each time. The simulator makes the folder again when it's
# missing, so a damaged one is deleted here, inside the turn. One that was running is started again afterwards.
WALLPAPER="$HOME/Library/Developer/CoreSimulator/Devices/$UDIDS[1]/data/Library/Application Support/PRBPosterExtensionDataStore"
for wallpaper in $WALLPAPER/*/Extensions/*/configurations/*(N/); do
  [[ -e $wallpaper/com.apple.posterkit.provider.descriptor.identifier ]] && continue
  print -u2 "$NAME has damaged wallpapers, which crash PosterBoard. Replacing them."
  booted=$(xcrun simctl list devices booted)
  [[ $booted != *$UDIDS[1]* ]] || xcrun simctl shutdown $UDIDS[1]
  rm -rf $WALLPAPER || print -u2 "Couldn't delete all of $WALLPAPER"
  [[ $booted != *$UDIDS[1]* ]] || xcrun simctl bootstatus $UDIDS[1] -b >/dev/null
  break
done
export SIMULATOR_NAME=$NAME SIMULATOR_UDID=$UDIDS[1]
exec "$@"
