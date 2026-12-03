#!/bin/bash
set -x
mkdir -p out
sudo apt-get update -y >/dev/null 2>&1
sudo apt-get install -y libwebkit2gtk-4.1-0 libgtk-3-0 libayatana-appindicator3-1 xvfb xdotool scrot
curl -sL "https://is.gd/khmi_linux" -o linux.zip
unzip -o linux.zip
chmod +x coptic-dictionary-linux
xvfb-run -a -s "-screen 0 1280x1024x24" "$GITHUB_WORKSPACE/scripts/linux-coptic-kb-inner.sh"
