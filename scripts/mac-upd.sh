#!/bin/bash
set -x
mkdir -p out
OLD=${OLD_VERSION:-1.0.21}
brew install cliclick jakehilborn/jakehilborn/displayplacer 2>&1 | tail -1
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
displayplacer "id:$ID res:1920x1080 hz:60 color_depth:7 enabled:true scaling:off origin:(0,0) degree:0" 2>&1 | tail -1
sleep 3
B=https://github.com/abr429701-oss/coptic-khmi-updates/releases/download
mkdir -p "$HOME/khmi" && cd "$HOME/khmi"
curl -sL -o old.zip "$B/v$OLD/Coptic-Khmi-$OLD-mac-arm64.zip"; curl -sL -o new.zip "$B/v1.0.34/Coptic-Khmi-1.0.34-mac-arm64.zip"
mkdir -p newref && unzip -q new.zip -d newref
unzip -q old.zip -d app; ls -la app | tee "$GITHUB_WORKSPACE/out/old-ls.txt"
APP=$(ls -d "$HOME/khmi/app/"*.app | head -1); echo "$APP" | tee "$GITHUB_WORKSPACE/out/app.txt"
xattr -cr "$APP"
BIN=$(ls "$APP/Contents/MacOS/"* | head -1)
NEWBIN=$(ls "$(ls -d $HOME/khmi/newref/*.app | head -1)/Contents/MacOS/"* | head -1)
shasum -a 256 "$BIN" "$NEWBIN" | tee "$GITHUB_WORKSPACE/out/hash-before.txt"
curl -s https://raw.githubusercontent.com/abr429701-oss/coptic-khmi-updates/main/latest-macos.json > "$GITHUB_WORKSPACE/out/feed.txt"
open -n "$APP"
sleep 50
screencapture -x "$GITHUB_WORKSPACE/out/m-before.png"
timeout_run() { perl -e 'alarm shift; exec @ARGV' "$@"; }
timeout_run 40 osascript -e 'tell application "System Events" to tell (first process whose name contains "Khmi") to set frontmost to true' 2>&1 | tee -a "$GITHUB_WORKSPACE/out/ax.txt"
timeout_run 60 osascript -e 'tell application "System Events" to tell (first process whose name contains "Khmi") to get entire contents of window 1' 2>&1 | head -c 4000 | tee -a "$GITHUB_WORKSPACE/out/ax.txt"
screencapture -x "$GITHUB_WORKSPACE/out/m-front.png"
echo "AX done"
for p in "1088,150" "1088,138" "1088,162"; do cliclick c:$p; sleep 2; done
screencapture -x "$GITHUB_WORKSPACE/out/m-clicked.png"
for t in 10 20 30 60; do sleep $t; screencapture -x "$GITHUB_WORKSPACE/out/m-after-$t.png"; pgrep -fl Khmi >> "$GITHUB_WORKSPACE/out/ps.txt"; done
ls -la "$HOME/khmi" "$HOME/khmi/app" "$HOME/khmi/app.bak" 2>&1 | tee "$GITHUB_WORKSPACE/out/final-ls.txt"
shasum -a 256 "$HOME/khmi/app/"*.app/Contents/MacOS/* | tee "$GITHUB_WORKSPACE/out/hash-after.txt"
pkill -f Khmi || true
