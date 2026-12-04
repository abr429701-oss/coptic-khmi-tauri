#!/bin/bash
# Real Mac zip install: Chrome -> short link -> zip -> Finder extract -> move to Applications -> open -> Gatekeeper -> xattr in Terminal -> open.
command -v timeout >/dev/null 2>&1 || { command -v gtimeout >/dev/null 2>&1 && timeout(){ gtimeout "$@"; } || timeout(){ shift; "$@"; }; }
set -x
mkdir -p out
brew install cliclick ffmpeg jakehilborn/jakehilborn/displayplacer 2>&1 | tail -2
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
displayplacer "id:$ID res:1920x1080 hz:60 color_depth:7 enabled:true scaling:off origin:(0,0) degree:0" 2>&1 | tail -1
sleep 4
LINK="https://is.gd/khmi_mac_m1"
pkill -f "Coptic Khmi" 2>/dev/null || true
xattr -dr com.apple.quarantine "/Applications/Google Chrome.app" 2>&1 | tail -1
spctl --add "/Applications/Google Chrome.app" 2>&1 | tail -1
rm -rf "$HOME/Downloads"/* "/Applications/Coptic Khmi.app" 2>/dev/null
mkdir -p "$HOME/Downloads"
# warm up Terminal off-camera (first launch is slow on the runner)
timeout 25 osascript -e 'tell application "Terminal" to do script ""' >/dev/null 2>&1; sleep 15
timeout 25 osascript -e 'tell application "Terminal" to quit' >/dev/null 2>&1; sleep 3
: > out/timeline.txt
START=0
beat() { echo "$(( $(date +%s) - START )) $1" >> out/timeline.txt; }
shot() { screencapture -x "out/m-$1.png"; }
DEV=0
ffmpeg -y -f avfoundation -framerate 30 -capture_cursor 1 -i "$DEV:none" -vf "scale=1920:1080,fps=30" -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -t 420 out/install.mp4 > out/rec.log 2>&1 &
RECPID=$!
sleep 5
START=$(date +%s)
beat start
shot 01-desktop
open -na "Google Chrome" --args --user-data-dir=/tmp/chr --no-first-run --no-default-browser-check --disable-features=Translate --start-maximized "https://github.com/abr429701-oss/coptic-khmi-updates/releases/tag/v1.0.34"
sleep 20
open -a "Google Chrome"; sleep 2
beat browser_open
shot 02-chrome
cliclick kd:cmd t:l ku:cmd; sleep 1
beat type_link
cliclick -w 90 t:"$LINK"; sleep 1
shot 03-typed
cliclick kp:return
sleep 6
beat download_started
shot 04-after-enter
for i in $(seq 1 40); do ls "$HOME/Downloads" | grep -qE "\.zip$" && break; sleep 2; done
ls -la "$HOME/Downloads" | tee out/downloads-ls.txt
beat downloaded
shot 05-downloaded
ls "$HOME/Downloads"/*.zip >/dev/null 2>&1 || { echo "NO ZIP"; kill -INT $RECPID; wait $RECPID; exit 0; }
sleep 3
pkill -x "Google Chrome"; sleep 2
# Finder: show Downloads, extract zip
open "$HOME/Downloads"; sleep 4
timeout 25 osascript -e 'tell application "Finder" to activate' -e 'tell application "Finder" to set bounds of front window to {200,120,1720,900}'; sleep 2
beat finder_downloads
shot 06-finder
ZIP=$(ls "$HOME/Downloads"/*.zip | head -1)
timeout 25 osascript -e "tell application \"Finder\" to select (POSIX file \"$ZIP\" as alias)"; sleep 2
beat zip_selected
shot 07-zip-selected
cliclick kd:cmd t:o ku:cmd
sleep 8
beat extracted
shot 08-extracted
ls -la "$HOME/Downloads" | tee out/downloads-after.txt
APP=$(ls -d "$HOME/Downloads"/*.app 2>/dev/null | head -1)
echo "app=$APP"
[ -z "$APP" ] && { kill -INT $RECPID; wait $RECPID; exit 0; }
timeout 25 osascript -e "tell application \"Finder\" to select (POSIX file \"$APP\" as alias)"; sleep 2
shot 09-app-selected
cliclick kd:cmd t:c ku:cmd; sleep 1
cliclick kd:cmd,shift t:a ku:cmd,shift; sleep 3
shot 10-applications
cliclick kd:cmd,alt t:v ku:cmd,alt; sleep 4
beat moved_to_applications
shot 11-moved
ls -d "/Applications/Coptic Khmi.app" | tee out/moved.txt
xattr "/Applications/Coptic Khmi.app" | tee out/xattr-before.txt
timeout 25 osascript -e 'tell application "Finder" to select (POSIX file "/Applications/Coptic Khmi.app" as alias)'; sleep 2
shot 12-select-app
cliclick kd:cmd t:o ku:cmd
beat double_click_open
sleep 6
shot 13-gatekeeper
sleep 3
shot 14-gatekeeper2
cliclick kp:esc; sleep 2
beat gatekeeper_dismissed
shot 15-dismissed
ls -d "/Applications/Coptic Khmi.app" | tee out/still-there.txt
timeout 25 osascript -e 'tell application "Terminal" to activate' -e 'tell application "Terminal" to do script ""' -e 'tell application "Terminal" to set bounds of front window to {100,100,1820,700}' -e 'tell application "Terminal" to set font size of current settings of front window to 26'
sleep 4
beat terminal_open
shot 16-terminal
cliclick -w 110 t:'xattr -dr com.apple.quarantine "/Applications/Coptic Khmi.app"'
sleep 2
shot 17-typed
cliclick kp:return; sleep 3
beat xattr_done
xattr "/Applications/Coptic Khmi.app" | tee out/xattr-after.txt
shot 18-after-xattr
timeout 25 osascript -e 'tell application "Finder" to activate'; sleep 2
timeout 25 osascript -e 'tell application "Finder" to select (POSIX file "/Applications/Coptic Khmi.app" as alias)'; sleep 2
cliclick kd:cmd t:o ku:cmd
beat open_again
for i in $(seq 1 40); do sleep 2; curl -s --max-time 2 -o /dev/null http://127.0.0.1:47839/ && break; done
beat app_serving
shot 19-launch
sleep 6
timeout 25 osascript -e 'tell application "System Events" to tell process "Coptic Khmi" to set position of window 1 to {0,25}' -e 'tell application "System Events" to tell process "Coptic Khmi" to set size of window 1 to {1920,1055}'
sleep 3
beat app_up
shot 20-app
sleep 12
shot 21-app2
beat end
sleep 3
kill -INT $RECPID 2>/dev/null; wait $RECPID 2>/dev/null
cat out/timeline.txt
pkill -f "Coptic Khmi" || true
echo MAC_INSTALL_DONE
