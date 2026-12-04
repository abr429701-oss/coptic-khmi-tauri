#!/bin/bash
# Targeted audio QA (mac): hard-fail audio completion + disk evidence + offline relaunch.
set -x
mkdir -p out
VER="${VERSION:-1.0.32}"
CAP="${CAP_MIN:-45}"
TOTAL=15022
brew install jq 2>/dev/null || true
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
DATA="$HOME/Library/Application Support/com.khmi.copticdictionary.desktop"
pkill -f "Coptic Khmi" 2>/dev/null || true; sleep 2
LSQ() { python3 scripts/lsq.py "$1" "$HOME/Library/WebKit" "$HOME/Library/Containers" "$HOME/Library/Caches" "$DATA"; }
disk_ev() {
  { echo "--- disk evidence"; find "$HOME/Library" -maxdepth 6 \( -iname '*.sqlite3' -o -iname '*.localstorage' -o -iname 'CacheStorage' \) 2>/dev/null | grep -i -E "khmi|coptic" | head -30
    for d in $(find "$HOME/Library" -type d -iname 'CacheStorage' 2>/dev/null | grep -i -E "khmi|coptic"); do echo "$d files=$(find "$d" -type f | wc -l)"; done
    du -sm "$HOME/Library/WebKit/com.khmi.copticdictionary.macos" "$DATA" 2>/dev/null; } | tee -a out/disk-evidence.txt
}
open "Coptic Khmi.app"
for i in $(seq 1 60); do [ -s "$DATA/notification-schedule.json" ] && break; sleep 5; done
OK=0
for i in $(seq 1 $CAP); do
  a=$(LSQ '@coptic/audio_index_v6'); p=$(LSQ '@coptic/pending_audio_queue_v4')
  echo "min=$i audio=$a pending=$p"
  al=$(echo "$a" | jq -r '.len // 0'); pl=$(echo "$p" | jq -r '.len // 0')
  if [ "$al" -ge "$TOTAL" ] && [ "$pl" = "0" ]; then OK=1; echo "AUDIO_COMPLETE audio_index=$al pending=$pl" | tee out/audio-complete.txt; break; fi
  sleep 60
done
[ "$OK" = 1 ] || echo "AUDIO_INCOMPLETE last audio=$a pending=$p" | tee out/audio-complete.txt
sleep 10; screencapture -x out/qa-1-audio-complete.png || true

if [ "${UI_QA:-0}" = 1 ] && [ "$OK" = 1 ]; then
  brew install cliclick 2>/dev/null || true
  osascript -e 'tell application "Coptic Khmi" to activate' || true; sleep 2
  cliclick c:42,106; sleep 3; screencapture -x out/ui-1-sheet-open.png
  cliclick c:512,658; sleep 3; screencapture -x out/ui-2-after-tap-button.png
  cliclick c:422,450; sleep 3; screencapture -x out/ui-3-after-cancel.png
fi
disk_ev
pkill -f "Coptic Khmi"; sleep 6
LSQ '@coptic/audio_index_v6' | tee out/after-quit-online.json
sudo ifconfig en0 down; sleep 3
ping -c1 -t3 8.8.8.8 > out/ping-offline.txt 2>&1 || echo "network is down (expected)" | tee -a out/ping-offline.txt
open "Coptic Khmi.app"; sleep 60
screencapture -x out/qa-3-offline-home.png || true
if [ "${UI_QA:-0}" = 1 ]; then cliclick c:42,106; sleep 3; screencapture -x out/ui-4-offline-sheet.png || true; fi
LSQ '@coptic/audio_index_v6' | tee out/offline-final.json
LSQ '@coptic/pending_audio_queue_v4' | tee out/offline-pending.json
pkill -f "Coptic Khmi"; sleep 2; sudo ifconfig en0 up
ol=$(jq -r '.len // 0' out/offline-final.json)
if [ "$OK" = 1 ] && [ "$ol" -ge "$TOTAL" ]; then echo "AUDIO_QA_PASS mac online=$TOTAL offline=$ol" | tee out/verdict.txt; exit 0; else echo "AUDIO_QA_FAIL mac ok=$OK offline=$ol" | tee out/verdict.txt; exit 1; fi
