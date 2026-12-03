#!/bin/bash
set -x
./coptic-dictionary-linux &
sleep 75
scrot out/ck-0-home.png
xdotool mousemove 87 262 click 1
sleep 2
scrot out/ck-1-keyboard.png
xdotool mousemove 55 769 click 1
sleep 1
xdotool mousemove 480 769 click 1
sleep 1
xdotool mousemove 1013 701 click 1
sleep 1
xdotool mousemove 587 769 click 1
sleep 1
scrot out/ck-2-typed.png
