#!/bin/bash
# Record the real Mac app: a scripted tour with a timeline log, silent footage only.
set -x
mkdir -p out
VER="${VERSION:-1.0.34}"
TOTAL=15022
CAP="${CAP_MIN:-45}"
brew install cliclick jq 2>/dev/null || true
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
DATA="$HOME/Library/Application Support/com.khmi.copticdictionary.desktop"
LSQ() { python3 scripts/lsq.py "$1" "$HOME/Library/WebKit" "$HOME/Library/Containers" "$HOME/Library/Caches" "$DATA"; }
IDX() { LSQ '@coptic/audio_index_v6' | jq -r '.len // 0'; }
pkill -f "Coptic Khmi" 2>/dev/null || true; sleep 2
open "Coptic Khmi.app"
screencapture -V 3 -v out/rectest.mov > out/rec-test.log 2>&1 || true
if [ "$(wc -c < out/rectest.mov 2>/dev/null || echo 0)" -gt 10000 ]; then REC=screencapture; else
  REC=ffmpeg; brew install ffmpeg >/dev/null 2>&1 || true
  ffmpeg -f avfoundation -list_devices true -i "" 2>&1 | grep -iE "screen|avfoundation" | tee out/ffdev.txt || true
fi
echo "recorder=$REC test_bytes=$(wc -c < out/rectest.mov 2>/dev/null)" | tee out/recorder.txt

for i in $(seq 1 60); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
OK=0
for i in $(seq 1 $CAP); do
  a=$(IDX); p=$(LSQ '@coptic/pending_audio_queue_v4' | jq -r '.len // 0')
  echo "min=$i audio=$a pending=$p"
  if [ "$a" -ge "$TOTAL" ] && [ "$p" = "0" ]; then OK=1; echo "AUDIO_COMPLETE audio_index=$a pending=$p" | tee out/audio-complete.txt; break; fi
  sleep 60
done
[ "$OK" = 1 ] || { echo "AUDIO_INCOMPLETE last=$a" | tee out/audio-complete.txt; }
osascript -e 'tell application "Coptic Khmi" to activate' || true
sleep 30
screencapture -x out/pre-home.png
: > out/timeline.txt
START=$(date +%s)
beat() { echo "$(( $(date +%s) - START )) $1" >> out/timeline.txt; }
DUR=170
if [ "$REC" = screencapture ]; then screencapture -V $DUR -v out/tour.mov > out/rec.log 2>&1 & else
  (brew install ffmpeg >/dev/null 2>&1; ffmpeg -y -f avfoundation -framerate 30 -i "1:none" -t $DUR -pix_fmt yuv420p out/tour.mp4 > out/rec.log 2>&1) &
fi
RECPID=$!
sleep 3
beat intro
sleep 8
beat search
cliclick c:500,325; sleep 2
osascript -e 'set the clipboard to "ⲛⲟⲩⲧⲉ"' >/dev/null 2>&1
cliclick kd:cmd t:v ku:cmd; sleep 4
beat results
cliclick c:500,442; sleep 4
beat wordpage
cliclick c:512,489; sleep 3
cliclick c:887,623; sleep 2
beat learn
cliclick c:983,120; sleep 2
cliclick c:981,107; sleep 2; cliclick c:150,277; sleep 6
beat bible
cliclick c:981,107; sleep 2; cliclick c:150,347; sleep 6
beat training
cliclick c:981,107; sleep 2; cliclick c:150,486; sleep 6
beat favorites
cliclick c:981,107; sleep 2; cliclick c:150,555; sleep 6
beat history
cliclick c:981,107; sleep 2; cliclick c:150,624; sleep 6
beat sync
cliclick c:981,107; sleep 2; cliclick c:150,207; sleep 3
cliclick c:43,107; sleep 5
beat confirm
cliclick c:500,659; sleep 4
cliclick c:594,443; sleep 3
beat offline
cliclick c:43,160; sleep 2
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
sleep 18
beat offline_sheet
cliclick c:43,107; sleep 5
beat offline_label
cliclick c:500,659; sleep 3
cliclick c:594,443; sleep 2
cliclick c:43,160; sleep 2
beat offline_search
cliclick c:500,325; sleep 2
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
echo TOUR_DONE
