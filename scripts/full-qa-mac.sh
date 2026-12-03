#!/bin/bash
# Full QA (mac): word-of-day fire test, audio download to 15,022 with a
# storage-based completion signal (WKWebView localStorage sqlite), entries-file
# persistence proof, daily_word schedule assertion, offline relaunch (en0 down,
# loopback kept) with the full library.
set -x
mkdir -p out
VER="${VERSION:-1.0.30}"
brew install jq cliclick 2>/dev/null || true
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
DATA="$HOME/Library/Application Support/com.khmi.copticdictionary.desktop"
TOTAL=15022
pkill -f "Coptic Khmi" 2>/dev/null || true
sleep 2

# Read one AsyncStorage (localStorage) key from WKWebView's sqlite stores.
lsq() {
  local key="$1" f
  for f in "$DATA"/localstorage/*.localstorage $(find "$HOME/Library/WebKit" "$HOME/Library/Containers" -name "*.localstorage" 2>/dev/null); do
    [ -f "$f" ] || continue
    rm -f /tmp/lsval
    sqlite3 "$f" "SELECT writefile('/tmp/lsval', value) FROM ItemTable WHERE key='$key' LIMIT 1;" 2>/dev/null
    [ -f /tmp/lsval ] && { tr -d '\0' < /tmp/lsval; return 0; }
  done
  return 1
}
audio_done() { lsq '@coptic/audio_index_v6' | jq 'length' 2>/dev/null || echo 0; }
pending() { local v; v=$(lsq '@coptic/pending_audio_queue_v4'); [ -z "$v" ] && { echo 0; return; }; echo "$v" | jq 'length' 2>/dev/null || echo -1; }

open "Coptic Khmi.app"
for i in $(seq 1 180); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
cp "$DATA/notification-schedule.json" out/schedule-synced.json 2>/dev/null || echo NO_SCHED_FILE
jq '{count:(.items|length), types:([.items[].type]|unique)}' out/schedule-synced.json 2>/dev/null || true
# debug: show which localstorage stores exist (validates the lsq paths)
{ find "$HOME/Library/WebKit" "$HOME/Library/Containers" "$DATA" -name "*.localstorage*" 2>/dev/null | head -20; echo "--- dirs:"; find "$HOME/Library/WebKit" "$HOME/Library/Containers" -maxdepth 4 -type d -name "LocalStorage" 2>/dev/null | head; } | tee out/localstorage-files.txt

# --- audio download: storage-based completion, cap 150 min ---
for i in $(seq 1 150); do
  d=$(audio_done); p=$(pending)
  echo "audio_index=$d pending=$p"
  if [ "$d" -ge "$TOTAL" ] && [ "$p" = "0" ]; then echo "AUDIO_COMPLETE audio_index=$d pending=$p" | tee out/audio-complete.txt; break; fi
  sleep 60
done
lsq '@coptic/pending_audio_queue_v4' > out/pending-queue-final.json || true
lsq '@coptic/audio_index_v6' > out/audio-index-final.json || true
echo "audio_index length: $(jq 'length' out/audio-index-final.json 2>/dev/null)" | tee -a out/audio-complete.txt
sleep 5
screencapture -x out/qa-1-audio-complete.png || true

# --- entries-file persistence proof (regression fix: was missing pre-fix) ---
ls -la "$DATA/docs/" 2>/dev/null | tee out/docs-after-download.txt
if [ -s "$DATA/docs/coptic-dictionary-v7.json" ]; then
  echo "entries file count: $(jq 'length' "$DATA/docs/coptic-dictionary-v7.json")" | tee out/entries-proof.txt
else
  echo "ENTRIES_FILE_MISSING" | tee out/entries-proof.txt
fi
cp "$DATA/notification-schedule.json" out/schedule-after-download.json 2>/dev/null || true
echo "schedule types after download: $(jq -r '[.items[].type] | group_by(.) | map("\(.[0])x\(length)") | join(" ")' out/schedule-after-download.json 2>/dev/null)" | tee out/daily-word-proof.txt
pkill -f "Coptic Khmi"; sleep 4

# --- word-of-day fire test ---
FIRED="$(( $(date +%s) - 60 ))000"
jq --argjson fa "$FIRED" '.items += [{"id":"qa-fire-test-1","type":"daily_word","fireAt":$fa,"title":"QA FIRE TEST","body":"qa fire test body"}]' out/schedule-synced.json > "$DATA/notification-schedule.json"
open "Coptic Khmi.app"
sleep 40
cp "$DATA/notification-schedule.json" out/schedule-after-fire.json
if jq -e '[.items[].id] | index("qa-fire-test-1") | not' out/schedule-after-fire.json >/dev/null; then echo "FIRE_PROOF: qa item removed, os_notify ran" | tee out/fire-proof.txt; else echo "FIRE_FAIL: qa item still pending" | tee out/fire-proof.txt; fi
screencapture -x out/qa-2-fire.png || true
pkill -f "Coptic Khmi"; sleep 4

# --- offline relaunch (en0 down; loopback stays up) with watchdog ---
FIRED2="$(( $(date +%s) - 60 ))000"
jq --argjson fa "$FIRED2" '.items += [{"id":"qa-fire-test-offline","type":"daily_word","fireAt":$fa,"title":"QA OFFLINE FIRE TEST","body":"qa offline fire test body"}]' "$DATA/notification-schedule.json" > /tmp/sched-offline-seed.json && cp /tmp/sched-offline-seed.json "$DATA/notification-schedule.json"
( sudo ifconfig en0 down; sleep 3; open "Coptic Khmi.app"; sleep 55; \
  echo "offline audio_index: $(audio_done)" | tee out/offline-count.txt; \
  ls -la "$DATA/docs/" 2>/dev/null > out/docs-offline.txt; \
  [ -s "$DATA/docs/coptic-dictionary-v7.json" ] && echo "offline entries file count: $(jq 'length' "$DATA/docs/coptic-dictionary-v7.json")" | tee -a out/entries-proof.txt; \
  cp "$DATA/notification-schedule.json" out/schedule-offline.json 2>/dev/null; \
  echo "schedule types offline: $(jq -r '[.items[].type] | group_by(.) | map("\(.[0])x\(length)") | join(" ")' out/schedule-offline.json 2>/dev/null)" | tee -a out/daily-word-proof.txt; \
  if jq -e '[.items[].id] | index("qa-fire-test-offline") | not' out/schedule-offline.json >/dev/null 2>&1; then echo "OFFLINE_FIRE_PROOF: qa offline item removed with en0 down" | tee -a out/fire-proof.txt; else echo "OFFLINE_FIRE_FAIL" | tee -a out/fire-proof.txt; fi; \
  screencapture -x out/qa-3-offline-home.png || true; \
  cliclick c:640,270; sleep 1; \
  cliclick c:640,380; sleep 3; \
  screencapture -x out/qa-4-offline-word.png || true; \
  cliclick c:640,780; sleep 3; \
  screencapture -x out/qa-5-offline-play.png || true; \
  pkill -f "Coptic Khmi"; sleep 2; sudo ifconfig en0 up ) || sudo ifconfig en0 up
sleep 8
echo QA_MAC_DONE
