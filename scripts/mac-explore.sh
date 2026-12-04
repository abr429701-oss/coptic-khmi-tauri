#!/bin/bash
# Explore the Mac app UI so the tour clicks can be scripted: home, drawer, search, word page.
set -x
mkdir -p out
VER="${VERSION:-1.0.34}"
brew install cliclick jq 2>/dev/null || true
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*mac-arm64.zip" -O mac.zip --clobber
ditto -xk mac.zip .
xattr -dr com.apple.quarantine "Coptic Khmi.app" 2>/dev/null || true
system_profiler SPDisplaysDataType 2>/dev/null | grep -i resolution > out/display.txt
(brew install displayplacer >/dev/null 2>&1 && displayplacer list > out/displayplacer.txt 2>&1) || true
open "Coptic Khmi.app"
sleep 70
screencapture -x out/e-01-home.png
cliclick c:995,91; sleep 3; screencapture -x out/e-02-drawer.png
cliclick c:500,700; sleep 2
# search: click the search field, paste a Coptic word
osascript -e 'set the clipboard to "ⲛⲟⲩⲧⲉ"' >/dev/null 2>&1
cliclick c:500,266; sleep 2; cliclick kd:cmd t:v ku:cmd; sleep 4; screencapture -x out/e-03-search-coptic.png
cliclick c:500,330; sleep 4; screencapture -x out/e-04-after-result-click.png
osascript -e 'set the clipboard to "الله"' >/dev/null 2>&1
cliclick c:500,266; sleep 1; cliclick kd:cmd t:a ku:cmd; sleep 1; cliclick kd:cmd t:v ku:cmd; sleep 4; screencapture -x out/e-05-search-arabic.png
screencapture -x out/e-06-final.png
pkill -f "Coptic Khmi" || true
echo EXPLORE_DONE
