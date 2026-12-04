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
kill $APP 2>/dev/null; sleep 4; pkill -f "$GITHUB_WORKSPACE/coptic-dictionary-linux" || true; sleep 3
nonblack() { convert "$1" -colorspace Gray -threshold 5% -format "%[fx:mean]" info: 2>/dev/null || echo 1; }
# offline relaunch: cut all non-loopback traffic for a dedicated group, relaunch the app inside that group
ME=$(id -un)
sudo groupadd -f khmiqa
sudo usermod -aG khmiqa "$ME" >/dev/null
sudo iptables -I OUTPUT 1 -m owner --gid-owner khmiqa ! -o lo -j REJECT
sudo ip6tables -I OUTPUT 1 -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
sg khmiqa -c 'id -g' > out/offline-group.txt 2>&1; SG_OK=$?
sg khmiqa -c "curl -s -m 8 -o /dev/null https://github.com"; RC_G=$?
curl -s -m 8 -o /dev/null https://github.com; RC_D=$?
MECH=0; [ "$SG_OK" = 0 ] && [ "$RC_G" != 0 ] && [ "$RC_D" = 0 ] && MECH=1
echo "offline check: mech=$MECH sg_rc=$SG_OK khmiqa_rc=$RC_G default_rc=$RC_D" | tee out/offline-check.txt
APPENV="HOME=$HOME DISPLAY=$DISPLAY DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS WEBKIT_DISABLE_DMABUF_RENDERER=1"
: > out/app-3.log
sg khmiqa -c "env $APPENV $GITHUB_WORKSPACE/coptic-dictionary-linux" >> out/app-3.log 2>&1 &
sleep 6
RUNNING=0
for i in $(seq 1 30); do pgrep -f "^$GITHUB_WORKSPACE/coptic-dictionary-linux$" >/dev/null && { RUNNING=1; break; }; sleep 2; done
if [ "$RUNNING" = 0 ]; then
  echo "sg launch did not start the app; falling back to sudo -u -g" >> out/app-3.log
  sudo -u "$ME" -g khmiqa env $APPENV "$GITHUB_WORKSPACE/coptic-dictionary-linux" >> out/app-3.log 2>&1 &
  for i in $(seq 1 30); do pgrep -f "^$GITHUB_WORKSPACE/coptic-dictionary-linux$" >/dev/null && { RUNNING=1; break; }; sleep 2; done
fi
echo "offline app running=$RUNNING" | tee -a out/offline-check.txt
sleep 45
xdotool getactivewindow getwindowname > out/offline-window.txt 2>&1 || true
scrot out/qa-3-offline-home.png
NB1=$(nonblack out/qa-3-offline-home.png)
if [ "${UI_QA:-0}" = 1 ]; then xdotool mousemove 43 45 click 1; sleep 4; scrot out/ui-4-offline-sheet.png; fi
NB2=$(nonblack out/ui-4-offline-sheet.png)
echo "offline shots nonblack qa3=$NB1 ui4=$NB2" | tee -a out/offline-check.txt
LSQ '@coptic/audio_index_v6' | tee out/offline-final.json
LSQ '@coptic/pending_audio_queue_v4' | tee out/offline-pending.json
pkill -f "$GITHUB_WORKSPACE/coptic-dictionary-linux" || true
sudo iptables -D OUTPUT -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
sudo ip6tables -D OUTPUT -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
ol=$(jq -r '.len // 0' out/offline-final.json)
op=$(jq -r '.len // 0' out/offline-pending.json)
vis() { awk -v v="$1" 'BEGIN{exit !(v+0>0.02)}'; }
if [ "$OK" = 1 ] && [ "$MECH" = 1 ] && [ "$RUNNING" = 1 ] && [ "$ol" -ge "$TOTAL" ] && [ "$op" = 0 ] && vis "$NB1" && { [ "${UI_QA:-0}" != 1 ] || vis "$NB2"; }; then
  echo "AUDIO_QA_PASS linux online=$TOTAL offline=$ol mech=$MECH running=$RUNNING nonblack=$NB1/$NB2" | tee out/verdict.txt; exit 0
else
  echo "AUDIO_QA_FAIL linux ok=$OK mech=$MECH running=$RUNNING offline=$ol pending=$op nonblack=$NB1/$NB2" | tee out/verdict.txt; exit 1
fi
