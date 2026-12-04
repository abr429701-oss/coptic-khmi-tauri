#!/bin/bash
set -x
cd "$GITHUB_WORKSPACE"
OLD=${OLD_VERSION:-1.0.21}
mkdir -p out /tmp/old && cd /tmp/old
curl -sL -o old.zip "https://github.com/abr429701-oss/coptic-khmi-updates/releases/download/v$OLD/Coptic-Khmi-$OLD-linux-x64.zip"
unzip -q old.zip; ls -la | tee "$GITHUB_WORKSPACE/out/old-ls.txt"
chmod +x coptic-dictionary-linux
curl -s "https://raw.githubusercontent.com/abr429701-oss/coptic-khmi-updates/main/latest-linux.json" | tee "$GITHUB_WORKSPACE/out/feed.txt"
LIBGL_ALWAYS_SOFTWARE=1 ./coptic-dictionary-linux > "$GITHUB_WORKSPACE/out/app.log" 2>&1 &
APID=$!
for t in 20 40 70 100; do sleep 20; scrot -o "$GITHUB_WORKSPACE/out/u-$t.png"; done
W=$(xdotool search --onlyvisible --name "Coptic" | head -1); echo "win=$W" | tee -a "$GITHUB_WORKSPACE/out/win.txt"
curl -s -m 5 http://127.0.0.1:47839/ | head -c 300 > "$GITHUB_WORKSPACE/out/root.txt"
kill $APID; tail -50 "$GITHUB_WORKSPACE/out/app.log"
