#!/bin/bash
set -x
mkdir -p out
brew install jakehilborn/jakehilborn/displayplacer cliclick 2>/dev/null || true
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
displayplacer "id:$ID res:1920x1080 hz:60 color_depth:7 enabled:true scaling:off origin:(0,0) degree:0" 2>&1 | tail -1
sleep 2
gh release download v1.0.34 --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
pkill -f "Coptic Khmi" 2>/dev/null || true; sleep 2
open "Coptic Khmi.app"
sleep 40
osascript -e 'tell application "System Events" to tell process "Coptic Khmi" to get {position, size} of window 1' 2>&1 | tee out/bounds-before.txt
osascript -e 'tell application "System Events" to tell process "Coptic Khmi"
set position of window 1 to {0, 25}
set size of window 1 to {1920, 1055}
end tell' 2>&1 | tee out/resize.log
sleep 3
osascript -e 'tell application "System Events" to tell process "Coptic Khmi" to get {position, size} of window 1' 2>&1 | tee out/bounds-after.txt
screencapture -x out/d-01-home.png
cliclick c:1875,105; sleep 3
screencapture -x out/d-02-drawer.png
cliclick c:150,207; sleep 4
cliclick c:960,330; sleep 2
osascript -e 'set the clipboard to "ⲛⲟⲩⲧⲉ"' >/dev/null 2>&1
cliclick kd:cmd t:v ku:cmd; sleep 5
screencapture -x out/d-03-results.png
cliclick c:960,450; sleep 4
screencapture -x out/d-04-wordpage.png
cliclick c:1850,120; sleep 3
cliclick c:45,105; sleep 5
screencapture -x out/d-05-sheet.png
echo COORDS2_DONE
