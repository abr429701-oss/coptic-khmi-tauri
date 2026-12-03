#!/bin/bash
set -x
cd "$GITHUB_WORKSPACE"
DATA="$HOME/.local/share/com.khmi.copticdictionary.desktop"
dbus-monitor "interface='org.freedesktop.Notifications'" > out/dbus.log 2>&1 &
./coptic-dictionary-linux > out/app-1.log 2>&1 &
APP=$!
for i in $(seq 1 180); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
cp "$DATA/notification-schedule.json" out/schedule-synced.json 2>/dev/null || echo NO_SCHED_FILE
jq '{count:(.items|length), types:([.items[].type]|unique), sample:.items[0:2]}' out/schedule-synced.json 2>/dev/null || true
for i in $(seq 1 360); do n=$(find "$DATA" -name '*.ogg' 2>/dev/null | wc -l); echo "ogg=$n"; [ "$n" -ge 15022 ] && break; sleep 10; done
echo "final ogg count: $(find "$DATA" -name '*.ogg' | wc -l)" | tee out/audio-count.txt
sleep 5
scrot out/qa-1-audio-complete.png
kill $APP; sleep 4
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
sudo unshare -n env DISPLAY="$DISPLAY" DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" WEBKIT_DISABLE_DMABUF_RENDERER=1 ./coptic-dictionary-linux > out/app-3.log 2>&1 &
APP=$!
sleep 55
echo "offline ogg count: $(find "$DATA" -name '*.ogg' | wc -l)" | tee out/offline-count.txt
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
