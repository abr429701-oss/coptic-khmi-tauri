#!/bin/bash
# Real Mac zip install: Safari -> short link -> download (auto-unzip) -> Finder move to Applications -> open -> Gatekeeper -> xattr in Terminal -> open.
set -x
mkdir -p out
brew install cliclick ffmpeg jakehilborn/jakehilborn/displayplacer 2>&1 | tail -2
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
displayplacer "id:$ID res:1920x1080 hz:60 color_depth:7 enabled:true scaling:off origin:(0,0) degree:0" 2>&1 | tail -1
sleep 4
LINK="https://is.gd/khmi_mac_m1"
pkill -f "Coptic Khmi" 2>/dev/null || true
rm -rf "$HOME/Downloads"/* "/Applications/Coptic Khmi.app" 2>/dev/null
mkdir -p "$HOME/Downloads"
: > out/timeline.txt
START=0
beat() { echo "$(( $(date +%s) - START )) $1" >> out/timeline.txt; }
shot() { screencapture -x "out/m-$1.png"; }
ffmpeg -f avfoundation -list_devices true -i "" 2>&1 | grep -iE "capture screen|avfoundation" | tee out/ffdev.txt
DEV=$(grep -iE "Capture screen 0" out/ffdev.txt | head -1 | sed -E 's/.*\[([0-9]+)\] Capture screen 0.*/\1/')
[ -z "$DEV" ] && DEV=1
echo "dev=$DEV"
# hide desktop clutter, quiet dock
osascript -e 'tell application "System Events" to set autohide of dock preferences to true' 2>/dev/null || true
ffmpeg -y -f avfoundation -framerate 30 -capture_cursor 1 -i "$DEV:none" -vf "scale=1920:1080,fps=30" -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -t 360 out/install.mp4 > out/rec.log 2>&1 &
RECPID=$!
sleep 5
START=$(date +%s)
beat start
shot 01-desktop
open -a Safari "https://github.com/abr429701-oss/coptic-khmi-updates/releases/tag/v1.0.34"
sleep 25
osascript -e 'tell application "Safari" to activate'; sleep 1
beat safari_open
shot 02-safari
cliclick kd:cmd t:l ku:cmd; sleep 1
beat type_link
cliclick -w 90 t:"$LINK"; sleep 1
shot 03-typed
cliclick kp:return
sleep 5
beat allow_dialog
shot 04-after-enter
sleep 3
cliclick kp:return
sleep 3
shot 04b-after-allow
for i in $(seq 1 60); do ls "$HOME/Downloads" | grep -qE "\.app$" && break; sleep 2; done
ls -la "$HOME/Downloads" | tee out/downloads-ls.txt
sleep 4
beat downloaded
shot 05-downloaded
ls "$HOME/Downloads"/*.app >/dev/null 2>&1 || { echo "NO APP IN DOWNLOADS"; ls -laR "$HOME/Downloads" | head; kill -INT $RECPID; wait $RECPID; exit 0; }
ls -laR "$HOME/Downloads" | head -30 | tee out/downloads-tree.txt
# Finder: show Downloads
open "$HOME/Downloads"; sleep 4
osascript -e 'tell application "Finder" to activate'; sleep 1
beat finder_downloads
shot 06-finder
APP=$(ls -d "$HOME/Downloads"/*.app 2>/dev/null | head -1)
echo "app=$APP"
osascript -e "tell application \"Finder\" to select (POSIX file \"$APP\" as alias)"; sleep 2
shot 07-selected
cliclick kd:cmd t:c ku:cmd; sleep 1
cliclick kd:cmd,shift t:a ku:cmd,shift; sleep 3
shot 08-applications
cliclick kd:cmd,alt t:v ku:cmd,alt; sleep 4
beat moved_to_applications
shot 09-moved
ls -d "/Applications/Coptic Khmi.app" | tee out/moved.txt
xattr "/Applications/Coptic Khmi.app" | tee out/xattr-before.txt
osascript -e 'tell application "Finder" to select (POSIX file "/Applications/Coptic Khmi.app" as alias)'; sleep 2
shot 10-select-app
cliclick kd:cmd t:o ku:cmd
beat double_click_open
sleep 6
shot 11-gatekeeper
sleep 4
shot 12-gatekeeper2
curl -s --max-time 3 -o /dev/null -w "serving=%{http_code}\n" http://127.0.0.1:47839/ | tee out/serving-before.txt
echo "--- procs"; pgrep -fl "Coptic Khmi" | tee out/procs-before.txt
cliclick kp:return; sleep 2
beat gatekeeper_dismissed
shot 13-dismissed
osascript -e 'tell application "Terminal" to activate' -e 'tell application "Terminal" to do script ""'
sleep 3
cliclick kd:cmd t:+ ku:cmd; sleep 0.5; cliclick kd:cmd t:+ ku:cmd; sleep 0.5; cliclick kd:cmd t:+ ku:cmd; sleep 1
beat terminal_open
shot 14-terminal
cliclick -w 110 t:'xattr -dr com.apple.quarantine "/Applications/Coptic Khmi.app"'
sleep 1.5
shot 15-typed
cliclick kp:return; sleep 2
beat xattr_done
xattr "/Applications/Coptic Khmi.app" | tee out/xattr-after.txt
shot 16-after-xattr
osascript -e 'tell application "Finder" to activate'; sleep 2
osascript -e 'tell application "Finder" to select (POSIX file "/Applications/Coptic Khmi.app" as alias)'; sleep 2
cliclick kd:cmd t:o ku:cmd
beat open_again
for i in $(seq 1 30); do sleep 2; curl -s --max-time 2 -o /dev/null http://127.0.0.1:47839/ && break; done
beat app_serving
shot 17-launch
sleep 8
osascript -e 'tell application "Coptic Khmi" to activate'; sleep 3
beat app_up
shot 18-app
sleep 15
shot 19-app2
beat end
sleep 3
kill -INT $RECPID 2>/dev/null; wait $RECPID 2>/dev/null
cat out/timeline.txt
pkill -f "Coptic Khmi" || true
echo MAC_INSTALL_DONE
