#!/bin/bash
set -x
mkdir -p out
VER="${VERSION:-1.0.29}"
brew install jq cliclick 2>/dev/null || true
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
DATA="$HOME/Library/Application Support/com.khmi.copticdictionary.desktop"
pkill -f "Coptic Khmi" 2>/dev/null || true
sleep 2
open "Coptic Khmi.app"
for i in $(seq 1 180); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
cp "$DATA/notification-schedule.json" out/schedule-synced.json 2>/dev/null || echo NO_SCHED_FILE
jq '{count:(.items|length), types:([.items[].type]|unique), sample:.items[0:2]}' out/schedule-synced.json 2>/dev/null || true
for i in $(seq 1 360); do n=$(find "$DATA" -name '*.ogg' 2>/dev/null | wc -l | tr -d ' '); echo "ogg=$n"; [ "$n" -ge 15022 ] && break; sleep 10; done
echo "final ogg count: $(find "$DATA" -name '*.ogg' | wc -l)" | tee out/audio-count.txt
sleep 5
screencapture -x out/qa-1-audio-complete.png || true
pkill -f "Coptic Khmi"; sleep 4
FIRED="$(( $(date +%s) - 60 ))000"
jq --argjson fa "$FIRED" '.items += [{"id":"qa-fire-test-1","type":"daily_word","fireAt":$fa,"title":"QA FIRE TEST","body":"qa fire test body"}]' out/schedule-synced.json > "$DATA/notification-schedule.json"
open "Coptic Khmi.app"
sleep 40
cp "$DATA/notification-schedule.json" out/schedule-after-fire.json
if jq -e '[.items[].id] | index("qa-fire-test-1") | not' out/schedule-after-fire.json >/dev/null; then echo "FIRE_PROOF: qa item removed, os_notify ran" | tee out/fire-proof.txt; else echo "FIRE_FAIL: qa item still pending" | tee out/fire-proof.txt; fi
screencapture -x out/qa-2-fire.png || true
pkill -f "Coptic Khmi"; sleep 4
# offline relaunch with watchdog: network always comes back in this same command
( sudo ifconfig en0 down; sleep 3; open "Coptic Khmi.app"; sleep 55; \
  echo "offline ogg count: $(find "$DATA" -name '*.ogg' | wc -l)" | tee out/offline-count.txt; \
  screencapture -x out/qa-3-offline-home.png || true; \
  cliclick c:640,270; sleep 1; \
  cliclick c:640,380; sleep 3; \
  screencapture -x out/qa-4-offline-word.png || true; \
  pkill -f "Coptic Khmi"; sleep 2; sudo ifconfig en0 up ) || sudo ifconfig en0 up
sleep 8
echo QA_MAC_DONE
