#!/bin/bash
# Offline-fire proof: with the network cut (netns, loopback kept up), a past-due
# schedule item must be consumed by the main-process scheduler and an OS
# notification emitted on the session bus. Stands in for the full-QA cycle when
# only this assertion is needed.
set -x
mkdir -p out
VER="${VERSION:-1.0.31}"
sudo apt-get update -y >/dev/null 2>&1
sudo apt-get install -y libwebkit2gtk-4.1-0 libgtk-3-0 libayatana-appindicator3-1 xvfb dbus-x11 unzip jq
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*linux*.zip" -O linux.zip --clobber
unzip -o linux.zip
chmod +x coptic-dictionary-linux
cat > /tmp/offline-fire-inner.sh <<'EOF2'
#!/bin/bash
set -x
DATA="$HOME/.local/share/com.khmi.copticdictionary.desktop"
mkdir -p "$DATA"
FIRED="$(( $(date +%s) - 60 ))000"
cat > "$DATA/notification-schedule.json" <<EOF3
{"items":[{"id":"qa-offline-fire-1","type":"daily_word","fireAt":${FIRED},"title":"QA OFFLINE FIRE TEST","body":"qa offline fire test body"}],"shownIds":[]}
EOF3
dbus-monitor "interface='org.freedesktop.Notifications'" > out/dbus.log 2>&1 &
MON=$!
cat > /tmp/offline-launch.sh <<EOF4
#!/bin/bash
ip link set lo up
exec env DISPLAY="$DISPLAY" DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" WEBKIT_DISABLE_DMABUF_RENDERER=1 "$GITHUB_WORKSPACE/coptic-dictionary-linux"
EOF4
chmod +x /tmp/offline-launch.sh
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 >/dev/null 2>&1 || true
unshare -U --map-user=$(id -u) -n /tmp/offline-launch.sh > out/app.log 2>&1 &
APP=$!
sleep 60
cp "$DATA/notification-schedule.json" out/schedule-after.json 2>/dev/null || true
grep -a "member=Notify" out/dbus.log | head -3 | tee out/dbus-notify.txt || true
if jq -e '[.items[].id] | index("qa-offline-fire-1") | not' out/schedule-after.json >/dev/null 2>&1 && [ -s out/dbus-notify.txt ]; then
  echo "OFFLINE_FIRE_PROOF: past-due item consumed + os_notify emitted with network cut" | tee out/offline-fire-proof.txt
else
  echo "OFFLINE_FIRE_FAIL" | tee out/offline-fire-proof.txt
fi
kill $APP $MON 2>/dev/null
EOF2
chmod +x /tmp/offline-fire-inner.sh
xvfb-run -a -s "-screen 0 1280x1024x24" dbus-run-session -- /tmp/offline-fire-inner.sh
