#!/bin/bash
# Build, install over the old copy on Jenna's iPhone, launch, and confirm it stays running.
# Adapted from Dan Romero's iOS quickstart. If the phone has the TestFlight copy, ask Jenna first: this replaces it until the next TestFlight install.
# With more than one iPhone paired, name one: scripts/phone.sh "<name>" (names: xcrun devicectl list devices).
# Keep the phone unlocked. Never uninstall to fix a problem: that erases the app's data.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=Blyg BUNDLE=net.jdbb.blyg OUT=DerivedData.noindex
LOG=$OUT/phone.log; mkdir -p "$OUT"
fail() { grep -E 'error:|ERROR:|FailureReason' "$LOG" | sort -u | head -20 || true; echo "$1 failed. Log: $LOG" >&2; exit 1; }
xcrun devicectl list devices --json-output "$OUT/devices.json" >"$LOG" 2>&1
FOUND=$(python3 -I -c 'import json, sys
d = [x for x in json.load(open(sys.argv[1]))["result"]["devices"]
     if x["hardwareProperties"].get("reality") == "physical"
     and x["hardwareProperties"].get("deviceType") == "iPhone"
     and x["connectionProperties"].get("pairingState") == "paired"
     and x["connectionProperties"].get("tunnelState") != "unavailable"
     and sys.argv[2] in ("", x["deviceProperties"].get("name"))]
for x in d: print(x["hardwareProperties"]["udid"], x["deviceProperties"].get("name"))' "$OUT/devices.json" "${1:-}")
[ -n "$FOUND" ] || { echo "No iPhone${1:+ named $1} connected. Plug it in, unlock it and trust this Mac." >&2; exit 1; }
[ "$(wc -l <<<"$FOUND" | tr -d ' ')" = 1 ] || { printf 'More than one iPhone. Name one: scripts/phone.sh "<name>"\n%s\n' "$FOUND" >&2; exit 1; }
UDID=${FOUND%% *}
xcodebuild -scheme "$APP" -destination "id=$UDID" -derivedDataPath "$OUT" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build >>"$LOG" 2>&1 || fail Build
xcrun devicectl device install app --device "$UDID" \
  "$OUT/Build/Products/Debug-iphoneos/$APP.app" >>"$LOG" 2>&1 || fail Install
xcrun devicectl device process launch --terminate-existing --device "$UDID" "$BUNDLE" >>"$LOG" 2>&1 || fail Launch
sleep 5
RUNNING=$(xcrun devicectl device info processes --device "$UDID" 2>>"$LOG") || fail "Process check"
grep -qF "$APP.app/$APP" <<<"$RUNNING" || {
  echo "$APP quit within 5 seconds. Crash reports: xcrun devicectl device info files --device $UDID --domain-type systemCrashLogs" >&2; exit 1; }
echo "$APP is running on ${FOUND#* }."
