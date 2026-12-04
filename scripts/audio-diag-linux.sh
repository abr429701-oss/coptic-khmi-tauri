#!/bin/bash
set -x
mkdir -p out
VER="${VERSION:-1.0.33}"
sudo apt-get update -y >/dev/null 2>&1
sudo apt-get install -y libwebkit2gtk-4.1-0 libgtk-3-0 libayatana-appindicator3-1 xvfb xdotool scrot dbus-x11 dbus unzip jq sqlite3 python3
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*linux*.zip" -O linux.zip --clobber
unzip -o linux.zip
chmod +x coptic-dictionary-linux
xvfb-run -a -s "-screen 0 1280x1024x24" dbus-run-session -- "$GITHUB_WORKSPACE/scripts/audio-diag-linux-inner.sh"
