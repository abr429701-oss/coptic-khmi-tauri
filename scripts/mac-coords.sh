#!/bin/bash
set -x
mkdir -p out
brew install jakehilborn/jakehilborn/displayplacer cliclick 2>/dev/null || true
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
displayplacer "id:$ID res:1920x1080 hz:60 color_depth:7 enabled:true scaling:off origin:(0,0) degree:0" 2>&1 | tail -2
sleep 2
screencapture -x out/c-00-desktop.png
gh release download v1.0.34 --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
open "Coptic Khmi.app"
sleep 45
screencapture -x out/c-01-home.png
osascript -e 'tell application "System Events" to tell process "Coptic Khmi" to get {position, size} of window 1' 2>&1 | tee out/winbounds.txt
cliclick c:1875,105; sleep 3
screencapture -x out/c-02-drawer.png
cliclick c:150,207; sleep 4
screencapture -x out/c-03-after-drawer.png
cliclick c:960,330; sleep 2
osascript -e 'set the clipboard to "ⲛⲟⲩⲧⲉ"' >/dev/null 2>&1
cliclick kd:cmd t:v ku:cmd; sleep 5
screencapture -x out/c-04-results.png
cliclick c:960,450; sleep 4
screencapture -x out/c-05-wordpage.png
cliclick c:1850,120; sleep 3
screencapture -x out/c-06-after-close.png
cliclick c:45,105; sleep 5
screencapture -x out/c-07-sheet.png
cliclick c:960,975; sleep 4
screencapture -x out/c-08-confirm.png
cliclick c:1100,660; sleep 2
screencapture -x out/c-09-final.png
pkill -f "Coptic Khmi" || true
echo COORDS_DONE
