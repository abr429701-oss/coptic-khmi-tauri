#!/bin/bash
set -x
mkdir -p out
brew install jakehilborn/jakehilborn/displayplacer 2>&1 | tail -2
which displayplacer || brew install displayplacer 2>&1 | tail -2
displayplacer list 2>&1 | tee out/displayplacer.txt | tail -30
system_profiler SPDisplaysDataType 2>&1 | head -30 | tee out/displays.txt
ID=$(displayplacer list 2>/dev/null | grep -o 'Persistent screen id: [^ ]*' | head -1 | awk '{print $NF}')
echo "screen_id=$ID"
displayplacer "id:$ID res:1920x1080 scaling:off origin:(0,0) degree:0" 2>&1 | tail -2
sleep 3
screencapture -x out/probe-1920.png
python3 - <<'PY'
import struct
try:
    b=open('out/probe-1920.png','rb').read(33)
    print('probe-1920 size', struct.unpack('>II', b[16:24]))
except Exception as e:
    print('probe read failed', e)
PY
displayplacer list 2>&1 | grep -iE "resolution|mode" | head -10
echo RES_DONE
