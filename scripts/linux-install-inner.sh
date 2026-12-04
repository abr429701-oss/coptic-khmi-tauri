#!/bin/bash
# Real Linux install as a user does it: browser -> short link -> zip -> terminal unzip, chmod, run. 30 fps.
set -x
cd "$GITHUB_WORKSPACE"
mkdir -p out "$HOME/Downloads"
shot() { scrot -o "out/i-$1.png"; }
START=0
beat() { echo "$(( $(date +%s) - START )) $1" >> out/timeline.txt; }
: > out/timeline.txt
LINK="https://is.gd/khmi_linux"
CHROME=$(command -v google-chrome || command -v google-chrome-stable || command -v chromium-browser || command -v chromium)
echo "browser: $CHROME" | tee out/browser.txt
xdotool mousemove 960 540
ffmpeg -y -f x11grab -framerate 30 -video_size 1920x1080 -i "$DISPLAY" -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -t 330 out/install.mp4 > out/rec.log 2>&1 &
RECPID=$!
START=$(date +%s)
sleep 3
beat start_blank
"$CHROME" --user-data-dir=/tmp/chr --no-first-run --no-default-browser-check --disable-features=Translate --window-position=0,0 --window-size=1920,1080 https://github.com/abr429701-oss/coptic-khmi-updates/releases/tag/v1.0.34 > out/chrome.log 2>&1 &
sleep 14
for i in $(seq 1 20); do CW=$(xdotool search --onlyvisible --name "Chrome" | head -1); [ -n "$CW" ] && break; sleep 1; done; sleep 4
CW=$(xdotool search --onlyvisible --name "Chrome" | head -1); echo "chrome win=$CW" >> out/win.log; xdotool windowfocus --sync $CW 2>>out/win.log; xdotool mousemove 960 500; sleep 2; xdotool click 1; sleep 1
beat browser_open
shot 01-browser
xdotool key ctrl+l; sleep 1
beat type_link
xdotool type --delay 90 "$LINK"; sleep 1.5
shot 02-typed
xdotool key Return
sleep 6
if ! ls "$HOME"/Downloads/*.zip >/dev/null 2>&1 && ! ls "$HOME"/Downloads/*.crdownload >/dev/null 2>&1; then echo "retry typing" >> out/win.log; xdotool windowfocus --sync $CW; xdotool key ctrl+l; sleep 1; xdotool type --delay 90 "$LINK"; sleep 1.5; xdotool key Return; sleep 6; fi
beat download_started
shot 03-after-enter
sleep 6
shot 04-after-wait
xdotool key ctrl+j; sleep 4
beat downloads_page
shot 05-downloads
sleep 4
ls -la "$HOME/Downloads" | tee out/downloads-ls.txt
pkill -f chrome; sleep 2
xterm -fa "DejaVu Sans Mono" -fs 22 -bg black -fg white -geometry 140x38+0+0 -e bash --noprofile --norc -c 'export PS1="\$ "; cd ~/Downloads; exec bash --noprofile --norc -i' > out/xterm.log 2>&1 &
sleep 4
XW=$(xdotool search --onlyvisible --class xterm | head -1); echo "xterm win=$XW" >> out/win.log; xdotool windowfocus --sync $XW 2>>out/win.log; xdotool mousemove 800 400; sleep 1
beat terminal_open
shot 06-terminal
xdotool type --delay 90 "ls"; xdotool key Return; sleep 2
beat unzip_cmd
xdotool type --delay 70 "unzip Coptic-Khmi-*-linux-x64.zip"; sleep 1; xdotool key Return; sleep 5
shot 07-unzipped
beat chmod_cmd
xdotool type --delay 70 "chmod +x coptic-dictionary-linux"; sleep 1; xdotool key Return; sleep 2
beat run_cmd
xdotool type --delay 70 "./coptic-dictionary-linux"; sleep 1.5
shot 08-before-run
xdotool key Return
beat app_launching
sleep 14
shot 09-launch
beat maximize
W=$(xdotool search --onlyvisible --name "Coptic" 2>/dev/null | head -1)
[ -z "$W" ] && W=$(xdotool search --onlyvisible --class "coptic" 2>/dev/null | head -1)
echo "app win=$W" >> out/win.log
xdotool windowmove "$W" 0 0 windowsize "$W" 1920 1080
sleep 3
xdotool windowmove "$W" 0 0 windowsize "$W" 1920 1080
sleep 12
beat app_full
shot 10-full
kill -INT $RECPID 2>/dev/null; wait $RECPID 2>/dev/null
cat out/timeline.txt
pkill -f coptic-dictionary-linux
echo INSTALL_LINUX_DONE
