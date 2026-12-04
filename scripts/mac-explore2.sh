#!/bin/bash
# Discovery pass at the video resolution: home, drawer, search, word page.
set -x
mkdir -p out
VER="${VERSION:-1.0.34}"
brew install cliclick jq displayplacer 2>/dev/null || true
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
PID=$(displayplacer list | awk '/Persistent screen id/{print $5}')
displayplacer "id:$PID res:1920x1080 hz:60 color_depth:7 scaling:off origin:(0,0) degree:0" > out/setres.txt 2>&1 || true
sleep 3
screencapture -x out/s-00-desktop.png
open "Coptic Khmi.app"
sleep 75
screencapture -x out/s-01-home.png
cliclick c:1877,107; sleep 3; screencapture -x out/s-02-drawer.png
cliclick c:150,277; sleep 4; screencapture -x out/s-03-learn.png
cliclick c:1877,107; sleep 2; cliclick c:150,207; sleep 3
cliclick c:960,325; sleep 2; screencapture -x out/s-04-search-focus.png
osascript -e 'set the clipboard to "ⲛⲟⲩⲧⲉ"' >/dev/null 2>&1
cliclick kd:cmd t:v ku:cmd; sleep 5; screencapture -x out/s-05-search-results.png
cliclick c:960,430; sleep 5; screencapture -x out/s-06-word-page.png
screencapture -x out/s-07-final.png
pkill -f "Coptic Khmi" || true
echo EXPLORE2_DONE
