#!/bin/bash
set -x
cd "$GITHUB_WORKSPACE"
OLD=${OLD_VERSION:-1.0.21}
mkdir -p out /tmp/old && cd /tmp/old
curl -sL -o old.zip "https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v$OLD/Coptic-Khmi-$OLD-linux-x64.zip"
unzip -q old.zip; ls -la | tee "$GITHUB_WORKSPACE/out/old-ls.txt"
chmod +x coptic-dictionary-linux
mkdir -p /tmp/newref && curl -sL -o /tmp/new.zip "https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v1.0.36/Coptic-Khmi-1.0.36-linux-x64.zip" && unzip -q /tmp/new.zip -d /tmp/newref
sha256sum coptic-dictionary-linux /tmp/newref/coptic-dictionary-linux | tee "$GITHUB_WORKSPACE/out/hash-before.txt"
curl -s "https://raw.githubusercontent.com/abr429701-oss/coptic-khmi-updates/main/latest-linux.json" | tee "$GITHUB_WORKSPACE/out/feed.txt"
LIBGL_ALWAYS_SOFTWARE=1 ./coptic-dictionary-linux > "$GITHUB_WORKSPACE/out/app.log" 2>&1 &
APID=$!
sleep 30
scrot -o "$GITHUB_WORKSPACE/out/u-before.png"
W=$(xdotool search --onlyvisible --name "Coptic" | head -1); echo "win=$W"
eval $(xdotool getwindowgeometry --shell $W); echo "geom $X $Y $WIDTH $HEIGHT" | tee -a "$GITHUB_WORKSPACE/out/win.txt"
BX=$(python3 -c "print(int($X+$WIDTH*0.60))"); BY=$(python3 -c "print(int($Y+$HEIGHT*0.122))")
xdotool mousemove $BX $BY; sleep 1; scrot -o "$GITHUB_WORKSPACE/out/u-hover.png"
xdotool click 1
sleep 8; if pgrep -f coptic-dictionary-linux >/dev/null && [ "$(sha256sum /tmp/old/coptic-dictionary-linux | cut -d" " -f1)" = "$(sha256sum /tmp/old/coptic-dictionary-linux | cut -d" " -f1)" ]; then scrot -o "$GITHUB_WORKSPACE/out/u-mid.png"; xdotool mousemove $BX $BY; sleep 1; xdotool click 1; echo reclicked >> "$GITHUB_WORKSPACE/out/win.txt"; fi
for t in 5 15 30 60 90; do sleep $t; scrot -o "$GITHUB_WORKSPACE/out/u-after-$t.png"; ls -la /tmp/old | head -8 >> "$GITHUB_WORKSPACE/out/ls-$t.txt"; pgrep -a coptic >> "$GITHUB_WORKSPACE/out/ps-$t.txt"; done
ls -la /tmp/old /tmp/old.bak /tmp/.khmi-update-staging 2>&1 | tee "$GITHUB_WORKSPACE/out/final-ls.txt"
sha256sum /tmp/old/coptic-dictionary-linux | tee "$GITHUB_WORKSPACE/out/hash-after.txt"
ls -l /tmp/old/coptic-dictionary-linux | tee -a "$GITHUB_WORKSPACE/out/final-ls.txt"
tail -30 "$GITHUB_WORKSPACE/out/app.log"
pkill -f coptic-dictionary-linux
