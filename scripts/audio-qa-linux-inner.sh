#!/bin/bash
# Targeted audio QA (linux): audio to 15,022 with zero pending (hard-fail), disk
# evidence, then offline relaunch (network cut) must still show 15,022.
set -x
cd "$GITHUB_WORKSPACE"
DATA="$HOME/.local/share/com.khmi.copticdictionary.desktop"
TOTAL=15022
CAP="${CAP_MIN:-45}"
LSQ() { python3 scripts/lsq.py "$1" "$HOME/.local/share" ; }
disk_ev() {
  { echo "--- disk evidence"; find "$HOME/.local/share" "$HOME/.cache" -type d -iname '*cache*' 2>/dev/null | head -20
    for d in $(find "$HOME/.local/share" "$HOME/.cache" -type d -iname 'CacheStorage' 2>/dev/null); do echo "$d files=$(find "$d" -type f | wc -l)"; done
    echo "data tree sizes:"; du -sm "$DATA" "$HOME/.cache" 2>/dev/null; } | tee -a out/disk-evidence.txt
}
./coptic-dictionary-linux > out/app-1.log 2>&1 &
APP=$!
for i in $(seq 1 60); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
OK=0
for i in $(seq 1 $CAP); do
  a=$(LSQ '@coptic/audio_index_v6'); p=$(LSQ '@coptic/pending_audio_queue_v4')
  echo "min=$i audio=$a pending=$p"
  al=$(echo "$a" | jq -r '.len // 0'); pf=$(echo "$p" | jq -r '.found'); pl=$(echo "$p" | jq -r '.len // 0')
  if [ "$al" -ge "$TOTAL" ] && [ "$pl" = "0" ]; then OK=1; echo "AUDIO_COMPLETE audio_index=$al pending=$pl (pending found=$pf)" | tee out/audio-complete.txt; break; fi
  sleep 60
done
[ "$OK" = 1 ] || { echo "AUDIO_INCOMPLETE last audio=$a pending=$p" | tee out/audio-complete.txt; }
sleep 10; scrot out/qa-1-audio-complete.png

if [ "${UI_QA:-0}" = 1 ] && [ "$OK" = 1 ]; then
  # UI phase at 100%: open the sync sheet, check button label, tap it, expect confirm, cancel
  xdotool mousemove 43 45 click 1; sleep 3; scrot out/ui-1-sheet-open.png
  xdotool mousemove 640 855 click 1; sleep 3; scrot out/ui-2-after-tap-button.png
  xdotool mousemove 722 549 click 1; sleep 3; scrot out/ui-3-after-cancel.png
fi
disk_ev
LSQ '@coptic/audio_index_v6' | tee out/online-final.json
kill $APP; sleep 4
# offline relaunch: drop all non-loopback traffic for a dedicated group, run the app as that group
sudo groupadd -f khmiqa
sudo iptables -I OUTPUT 1 -m owner --gid-owner khmiqa ! -o lo -j REJECT
sudo ip6tables -I OUTPUT 1 -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
ME=$(id -un)
if sudo -u "$ME" -g khmiqa curl -s -m 6 -o /dev/null https://github.com; then echo "OFFLINE_CHECK_FAIL: group can still reach github" | tee out/offline-check.txt; else echo "offline check: github unreachable for the app group (iptables owner rule active)" | tee out/offline-check.txt; fi
sudo -E -u "$ME" -g khmiqa env DISPLAY="$DISPLAY" DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" WEBKIT_DISABLE_DMABUF_RENDERER=1 "$GITHUB_WORKSPACE/coptic-dictionary-linux" > out/app-3.log 2>&1 &
APP=$!
sleep 60
scrot out/qa-3-offline-home.png
if [ "${UI_QA:-0}" = 1 ]; then xdotool mousemove 43 45 click 1; sleep 3; scrot out/ui-4-offline-sheet.png; fi
LSQ '@coptic/audio_index_v6' | tee out/offline-final.json
LSQ '@coptic/pending_audio_queue_v4' | tee out/offline-pending.json
pkill -f coptic-dictionary-linux; sudo iptables -D OUTPUT -m owner --gid-owner khmiqa ! -o lo -j REJECT; sudo ip6tables -D OUTPUT -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
ol=$(jq -r '.len // 0' out/offline-final.json)
if [ "$OK" = 1 ] && [ "$ol" -ge "$TOTAL" ] && ! grep -q OFFLINE_CHECK_FAIL out/offline-check.txt; then echo "AUDIO_QA_PASS linux online=$TOTAL offline=$ol" | tee out/verdict.txt; exit 0; else echo "AUDIO_QA_FAIL linux ok=$OK offline=$ol" | tee out/verdict.txt; exit 1; fi
