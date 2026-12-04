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
osascript -e 'tell application "System Events" to tell process "Coptic Khmi"
set position of window 1 to {0, 25}
set size of window 1 to {1920, 1055}
end tell' 2>&1 | tail -2
sleep 3
screencapture -x out/e-00-home.png
cliclick c:45,105; sleep 6
screencapture -x out/e-01-sheet.png
cliclick c:960,863; sleep 4
screencapture -x out/e-02-after-label.png
cliclick c:1100,700; sleep 2
screencapture -x out/e-03-after-cancel.png
cliclick c:45,105; sleep 4
screencapture -x out/e-04-after-sync.png
echo COORDS3_DONE
