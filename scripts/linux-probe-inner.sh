#!/bin/bash
set -x
cd "$GITHUB_WORKSPACE"
grid() { convert "$1" -stroke '#ffff0099' -strokewidth 1 $(for x in $(seq 0 100 1900); do echo -n "-draw 'line $x,0 $x,1080' "; done | sed "s/'//g") "$1.g.png" 2>/dev/null || true; }
gridf() { # draw grid + labels with python-free imagemagick
  local f="$1" cmd="convert $1 -fill none -stroke #ffff00aa -strokewidth 1"
  for x in $(seq 0 100 1900); do cmd="$cmd -draw 'line $x,0 $x,1080'"; done
  for y in $(seq 0 100 1000); do cmd="$cmd -draw 'line 0,$y 1920,$y'"; done
  cmd="$cmd -stroke none -fill #ffff00 -pointsize 14"
  for x in $(seq 0 200 1800); do cmd="$cmd -annotate +$((x+2))+12 $x"; done
  for y in $(seq 100 200 1000); do cmd="$cmd -annotate +2+$((y-2)) $y"; done
  eval "$cmd ${f%.png}-grid.png"
}
./coptic-dictionary-linux > out/app.log 2>&1 &
sleep 45
xwininfo -root -tree | head -30 > out/wins.txt
xdotool search --onlyvisible --name "" getwindowgeometry %@ 2>/dev/null | head -40 > out/geom.txt
scrot out/p0-home.png; gridf out/p0-home.png
xdotool mousemove 960 264 click 1; sleep 2
xdotool type --delay 250 "ⲁⲅⲁⲡⲏ"; sleep 4
scrot out/p1-typed.png; gridf out/p1-typed.png
xdotool mousemove 960 390 click 1; sleep 3
scrot out/p2-word.png; gridf out/p2-word.png
echo PROBE_DONE
