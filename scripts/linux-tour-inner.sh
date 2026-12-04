#!/bin/bash
# Real Linux app at 1920x1080 on Xvfb: scripted tour, timeline log, silent footage.
set -x
cd "$GITHUB_WORKSPACE"
DATA="$HOME/.local/share/com.khmi.copticdictionary.desktop"
TOTAL=15022
CAP="${CAP_MIN:-45}"
PROBE="${PROBE:-0}"
OY="${OY:-61}"   # content top offset difference vs mac coordinates
CY="${CY:-30}"   # centered items difference
LSQ() { python3 scripts/lsq.py "$1" "$HOME/.local/share"; }
IDX() { LSQ '@coptic/audio_index_v6' | jq -r '.len // 0'; }
PEND() { LSQ '@coptic/pending_audio_queue_v4' | jq -r '.len // 0'; }
APPBIN="$GITHUB_WORKSPACE/coptic-dictionary-linux"
FULL() {
  local W
  W=$(xdotool search --onlyvisible --name "Coptic" 2>/dev/null | head -1)
  [ -z "$W" ] && W=$(xdotool search --onlyvisible --class "coptic" 2>/dev/null | head -1)
  if [ -n "$W" ]; then xdotool windowmove "$W" 0 0 windowsize "$W" 1920 1080; fi
  echo "FULL win=$W" >> out/full.log
}
# click at mac-like coords: top-anchored y gets -OY
CT() { xdotool mousemove "$1" "$(( $2 - OY ))" click 1; }     # top anchored
CB() { xdotool mousemove "$1" "$2" click 1; }                  # bottom anchored
CC() { xdotool mousemove "$1" "$(( $2 - CY ))" click 1; }      # centered
shot() { scrot -o "out/s-$1.png"; }
typeword() { xdotool type --delay 260 "$1"; }
killapp() { pkill -f "$APPBIN" 2>/dev/null; sleep 4; }

"$APPBIN" > out/app-1.log 2>&1 &
for i in $(seq 1 60); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
sleep 10
OK=0
if [ "$PROBE" = 1 ]; then CAP=0; fi
FULL; sleep 3; FULL; sleep 3
: > out/dl-timeline.txt
DLSTART=$(date +%s)
ffmpeg -y -f x11grab -framerate 5 -video_size 1920x1080 -i "$DISPLAY" -c:v libx264 -preset ultrafast -crf 26 -pix_fmt yuv420p out/dl.mp4 > out/dl-rec.log 2>&1 &
DLPID=$!
sleep 3
CT 1884 108; sleep 2; CT 150 208; sleep 3
shot 00a-dlsheet
for i in $(seq 1 $CAP); do
  a=$(IDX); p=$(PEND)
  echo "min=$i audio=$a pending=$p"
  if [ "$a" -ge "$TOTAL" ] && [ "$p" = "0" ]; then OK=1; echo "AUDIO_COMPLETE audio_index=$a pending=$p" | tee out/audio-complete.txt; break; fi
  sleep 60
done
echo "dl_secs=$(( $(date +%s) - DLSTART ))" >> out/dl-timeline.txt
shot 00b-dl-end
sleep 3
kill -INT $DLPID 2>/dev/null; wait $DLPID 2>/dev/null
CT 36 105; sleep 3
shot 00c-dl-closed
[ "$OK" = 1 ] || echo "AUDIO_INCOMPLETE last=$(IDX) pending=$(PEND)" | tee out/audio-complete.txt
FULL; sleep 3; FULL; sleep 3
shot 00-home
: > out/timeline.txt
START=$(date +%s)
beat() { echo "$(( $(date +%s) - START )) $1" >> out/timeline.txt; }
ffmpeg -y -f x11grab -framerate 30 -video_size 1920x1080 -i "$DISPLAY" -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -t 235 out/tour.mp4 > out/rec.log 2>&1 &
RECPID=$!
sleep 4
beat intro
sleep 6
beat search
CT 960 324; sleep 2
typeword "ⲁⲅⲁⲡⲏ"; sleep 4
shot 01-typed
beat results
CT 960 450; sleep 4
shot 02-word
beat wordpage
CB 960 863; sleep 3
shot 03-audio
CB 1673 1000; sleep 2
shot 04-save
beat learn
CT 1886 121; sleep 2
shot 05-closed
CT 1884 108; sleep 2; shot 06-drawer
CT 150 278; sleep 6; shot 07-learn
beat bible
CT 1884 108; sleep 2; CT 150 348; sleep 6; shot 08-bible
beat training
CT 1884 108; sleep 2; CT 150 487; sleep 6; shot 09-training
beat favorites
CT 1884 108; sleep 2; CT 150 556; sleep 6; shot 10-fav
beat history
CT 1884 108; sleep 2; CT 150 625; sleep 6; shot 11-history
beat sync
CT 1884 108; sleep 2; CT 150 208; sleep 3
shot 12-sheet
CT 45 105; sleep 10
shot 13-sheet-after
beat confirm
CB 960 1036; sleep 4
shot 14-confirm
CC 1039 649; sleep 2
shot 15-cancel
xdotool key Escape; sleep 2
shot 15b-escape
xdotool mousemove 960 100 click 1; sleep 2
shot 15c-overlay
CT 36 276; sleep 2
shot 16-home
beat offline
ME=$(id -un)
sudo groupadd -f khmiqa
sudo usermod -aG khmiqa "$ME" >/dev/null
sudo iptables -I OUTPUT 1 -m owner --gid-owner khmiqa ! -o lo -j REJECT
sudo ip6tables -I OUTPUT 1 -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
sg khmiqa -c "curl -s -m 8 -o /dev/null https://github.com"; RC_G=$?
curl -s -m 8 -o /dev/null https://github.com; RC_D=$?
echo "offline check: khmiqa_rc=$RC_G default_rc=$RC_D" | tee out/offline-check.txt
beat reopen
killapp
APPENV="HOME=$HOME DISPLAY=$DISPLAY DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS WEBKIT_DISABLE_DMABUF_RENDERER=1"
sg khmiqa -c "env $APPENV $APPBIN" > out/app-3.log 2>&1 &
sleep 20
FULL; sleep 20; FULL
shot 17-offline-home
beat offline_sheet
CT 45 105; sleep 3
CT 36 105; sleep 1
CT 45 105; sleep 16
shot 18-offline-sheet
beat offline_label
CB 960 1036; sleep 4
shot 19-offline-confirm
CC 1039 649; sleep 2; xdotool key Escape; sleep 2
CT 36 276; sleep 2
beat offline_search
CT 960 324; sleep 2
typeword "ⲁⲅⲁⲡⲏ"; sleep 5
shot 20-offline-search
beat outro
sleep 6
beat end
wait $RECPID
sudo iptables -D OUTPUT -m owner --gid-owner khmiqa ! -o lo -j REJECT || true
killapp
ls -l out/; cat out/timeline.txt
echo TOUR_LINUX_DONE
