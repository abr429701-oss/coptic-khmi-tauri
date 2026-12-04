#!/bin/bash
set -x
mkdir -p out
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 || true
sudo apt-get update -y >/dev/null 2>&1
sudo apt-get install -y libwebkit2gtk-4.1-0 libgtk-3-0 libayatana-appindicator3-1 xvfb xdotool scrot dbus-x11 dbus unzip xterm ffmpeg x11-utils fonts-noto-core fonts-dejavu-core fonts-noto-color-emoji
xvfb-run -a -s "-screen 0 1920x1080x24" dbus-run-session -- "$GITHUB_WORKSPACE/scripts/linux-install-inner.sh"
