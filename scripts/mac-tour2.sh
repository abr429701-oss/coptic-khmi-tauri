#!/bin/bash
# Record the real Mac app at 1920x1080: scripted tour, timeline log, silent footage.
set -x
mkdir -p out
VER="${VERSION:-1.0.34}"
TOTAL=15022
CAP="${CAP_MIN:-45}"
brew install cliclick jq jakehilborn/jakehilborn/displayplacer 2>/dev/null || true
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
displayplacer "id:$ID res:1920x1080 hz:60 color_depth:7 enabled:true scaling:off origin:(0,0) degree:0" 2>&1 | tail -1
sleep 2
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
DATA="$HOME/Library/Application Support/com.khmi.copticdictionary.desktop"
LSQ() { python3 scripts/lsq.py "$1" "$HOME/Library/WebKit" "$HOME/Library/Containers" "$HOME/Library/Caches" "$DATA"; }
IDX() { LSQ '@coptic/audio_index_v6' | jq -r '.len // 0'; }
FULL() { osascript -e 'tell application "System Events" to tell process "Coptic Khmi"
set position of window 1 to {0, 25}
set size of window 1 to {1920, 1055}
end tell' >/dev/null 2>&1; }
pkill -f "Coptic Khmi" 2>/dev/null || true; sleep 2
open "Coptic Khmi.app"
for i in $(seq 1 60); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
OK=0
for i in $(seq 1 $CAP); do
  a=$(IDX); p=$(LSQ '@coptic/pending_audio_queue_v4' | jq -r '.len // 0')
  echo "min=$i audio=$a pending=$p"
  if [ "$a" -ge "$TOTAL" ] && [ "$p" = "0" ]; then OK=1; echo "AUDIO_COMPLETE audio_index=$a pending=$p" | tee out/audio-complete.txt; break; fi
  sleep 60
done
[ "$OK" = 1 ] || { echo "AUDIO_INCOMPLETE last=$a" | tee out/audio-complete.txt; }
FULL
osascript -e 'tell application "Coptic Khmi" to activate' || true
sleep 25
FULL
sleep 3
screencapture -x out/pre-home.png
: > out/timeline.txt
START=$(date +%s)
beat() { echo "$(( $(date +%s) - START )) $1" >> out/timeline.txt; }
DUR=215
screencapture -V $DUR -v out/tour.mov > out/rec.log 2>&1 &
RECPID=$!
sleep 3
beat intro
sleep 8
beat search
cliclick c:960,324; sleep 2
osascript -e 'set the clipboard to "ⲁⲅⲁⲡⲏ"' >/dev/null 2>&1
cliclick kd:cmd t:v ku:cmd; sleep 4
beat results
cliclick c:960,450; sleep 4
beat wordpage
cliclick c:960,786; sleep 3
cliclick c:1679,927; sleep 2
beat learn
cliclick c:1886,121; sleep 2
cliclick c:1884,108; sleep 2; cliclick c:150,278; sleep 6
beat bible
cliclick c:1884,108; sleep 2; cliclick c:150,348; sleep 6
beat training
cliclick c:1884,108; sleep 2; cliclick c:150,487; sleep 6
beat favorites
cliclick c:1884,108; sleep 2; cliclick c:150,556; sleep 6
beat history
cliclick c:1884,108; sleep 2; cliclick c:150,625; sleep 6
beat sync
cliclick c:1884,108; sleep 2; cliclick c:150,208; sleep 3
cliclick c:45,105; sleep 10
beat confirm
cliclick c:960,962; sleep 4
cliclick c:1039,649; sleep 2; cliclick kp:esc; sleep 2
cliclick c:36,276; sleep 2
beat offline
networksetup -setairportpower en0 off 2>/dev/null || true
sudo ifconfig en0 down 2>/dev/null || true
curl -s -m 6 -o /dev/null https://github.com && echo "OFFLINE_FAIL still reachable" | tee out/offline-check.txt || echo "offline: github unreachable" | tee out/offline-check.txt
open -a Safari "https://www.google.com" 2>/dev/null || true
sleep 8
beat reopen
osascript -e 'tell application "Safari" to quit' >/dev/null 2>&1 || true
sleep 1
cliclick kd:cmd t:q ku:cmd; sleep 2
open "Coptic Khmi.app"
sleep 32
FULL
sleep 3
beat offline_sheet
cliclick c:45,105; sleep 16
beat offline_label
cliclick c:960,962; sleep 4
cliclick c:1039,649; sleep 2; cliclick kp:esc; sleep 2
cliclick c:36,276; sleep 2
beat offline_search
cliclick c:960,324; sleep 2
osascript -e 'set the clipboard to "ⲁⲅⲁⲡⲏ"' >/dev/null 2>&1
cliclick kd:cmd t:v ku:cmd; sleep 5
beat outro
sleep 6
beat end
wait $RECPID
sudo ifconfig en0 up 2>/dev/null || true
networksetup -setairportpower en0 on 2>/dev/null || true
pkill -f "Coptic Khmi" 2>/dev/null || true
ls -l out/
cat out/timeline.txt
echo TOUR2_DONE
