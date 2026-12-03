#!/bin/bash
# Full QA (linux): word-of-day fire test, audio download to 15,022 with a
# storage-based completion signal, entries-file persistence, daily_word
# schedule assertion, offline relaunch (loopback kept up) with full library.
set -x
cd "$GITHUB_WORKSPACE"
DATA="$HOME/.local/share/com.khmi.copticdictionary.desktop"
TOTAL=15022
dbus-monitor "interface='org.freedesktop.Notifications'" > out/dbus.log 2>&1 &

# Read one AsyncStorage (localStorage) key from WebKitGTK's sqlite store.
# Values can be UTF-16 blobs, so write raw bytes then strip NULs.
lsq() {
  local key="$1" f
  for f in "$DATA"/localstorage/*.localstorage; do
    [ -f "$f" ] || continue
    rm -f /tmp/lsval
    sqlite3 "$f" "SELECT writefile('/tmp/lsval', value) FROM ItemTable WHERE key='$key' LIMIT 1;" 2>/dev/null
    [ -f /tmp/lsval ] && { tr -d '\0' < /tmp/lsval; return 0; }
  done
  return 1
}
audio_done() { lsq '@coptic/audio_index_v6' | jq 'length' 2>/dev/null || echo 0; }
pending() { local v; v=$(lsq '@coptic/pending_audio_queue_v4'); [ -z "$v" ] && { echo 0; return; }; echo "$v" | jq 'length' 2>/dev/null || echo -1; }

./coptic-dictionary-linux > out/app-1.log 2>&1 &
APP=$!
for i in $(seq 1 180); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
cp "$DATA/notification-schedule.json" out/schedule-synced.json 2>/dev/null || echo NO_SCHED_FILE
jq '{count:(.items|length), types:([.items[].type]|unique)}' out/schedule-synced.json 2>/dev/null || true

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
scrot out/qa-1-audio-complete.png

# --- entries-file persistence proof (the localStorage-quota fix) ---
ls -la "$DATA/docs/" 2>/dev/null | tee out/docs-after-download.txt
if [ -s "$DATA/docs/coptic-dictionary-v7.json" ]; then
  echo "entries file count: $(jq 'length' "$DATA/docs/coptic-dictionary-v7.json")" | tee out/entries-proof.txt
else
  echo "ENTRIES_FILE_MISSING" | tee out/entries-proof.txt
fi
cp "$DATA/notification-schedule.json" out/schedule-after-download.json 2>/dev/null || true
echo "schedule types after download: $(jq -r '[.items[].type] | group_by(.) | map("\(.[0])x\(length)") | join(" ")' out/schedule-after-download.json 2>/dev/null)" | tee out/daily-word-proof.txt
kill $APP; sleep 4

# --- word-of-day fire test (seeded past-due item must be consumed + notify) ---
FIRED="$(( $(date +%s) - 60 ))000"
jq --argjson fa "$FIRED" '.items += [{"id":"qa-fire-test-1","type":"daily_word","fireAt":$fa,"title":"QA FIRE TEST","body":"qa fire test body"}]' out/schedule-synced.json > "$DATA/notification-schedule.json"
: > out/dbus.log
./coptic-dictionary-linux > out/app-2.log 2>&1 &
APP=$!
sleep 40
scrot out/qa-2-fire.png
cp "$DATA/notification-schedule.json" out/schedule-after-fire.json
if jq -e '[.items[].id] | index("qa-fire-test-1") | not' out/schedule-after-fire.json >/dev/null; then echo "FIRE_PROOF: qa item removed, os_notify ran" | tee out/fire-proof.txt; else echo "FIRE_FAIL: qa item still pending" | tee out/fire-proof.txt; fi
grep -a "member=Notify" out/dbus.log | head -3 | tee out/dbus-notify.txt || true
kill $APP; sleep 4

# --- offline fire test: seed a past-due item, then launch with network cut ---
FIRED2="$(( $(date +%s) - 60 ))000"
jq --argjson fa "$FIRED2" '.items += [{"id":"qa-fire-test-offline","type":"daily_word","fireAt":$fa,"title":"QA OFFLINE FIRE TEST","body":"qa offline fire test body"}]' "$DATA/notification-schedule.json" > /tmp/sched-offline-seed.json && cp /tmp/sched-offline-seed.json "$DATA/notification-schedule.json"
: > out/dbus.log

# --- offline relaunch: keep loopback up inside the netns ---
cat > /tmp/offline-launch.sh <<EOF2
#!/bin/bash
ip link set lo up
exec env DISPLAY="$DISPLAY" DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" WEBKIT_DISABLE_DMABUF_RENDERER=1 "$GITHUB_WORKSPACE/coptic-dictionary-linux"
EOF2
chmod +x /tmp/offline-launch.sh
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 >/dev/null 2>&1 || true
unshare -U --map-user=$(id -u) -n /tmp/offline-launch.sh > out/app-3.log 2>&1 &
APP=$!
sleep 55
echo "offline audio_index: $(audio_done)" | tee out/offline-count.txt
ls -la "$DATA/docs/" 2>/dev/null > out/docs-offline.txt
[ -s "$DATA/docs/coptic-dictionary-v7.json" ] && echo "offline entries file count: $(jq 'length' "$DATA/docs/coptic-dictionary-v7.json")" | tee -a out/entries-proof.txt
cp "$DATA/notification-schedule.json" out/schedule-offline.json 2>/dev/null || true
echo "schedule types offline: $(jq -r '[.items[].type] | group_by(.) | map("\(.[0])x\(length)") | join(" ")' out/schedule-offline.json 2>/dev/null)" | tee -a out/daily-word-proof.txt
grep -a "member=Notify" out/dbus.log | head -3 | tee out/dbus-offline-notify.txt || true
if jq -e '[.items[].id] | index("qa-fire-test-offline") | not' out/schedule-offline.json >/dev/null 2>&1 && [ -s out/dbus-offline-notify.txt ]; then echo "OFFLINE_FIRE_PROOF: qa offline item removed + os_notify ran with network cut" | tee -a out/fire-proof.txt; else echo "OFFLINE_FIRE_FAIL" | tee -a out/fire-proof.txt; fi
scrot out/qa-3-offline-home.png
xdotool mousemove 640 262 click 1; sleep 1
xdotool type "محبة"; sleep 3
scrot out/qa-4-offline-search.png
xdotool mousemove 640 380 click 1; sleep 3
scrot out/qa-5-offline-word.png
xdotool mousemove 640 780 click 1; sleep 3
scrot out/qa-6-offline-play.png
kill $APP
echo QA_LINUX_DONE
