#!/bin/bash
# Short diagnostic: which entry set does the audio download worker use, and does it
# match the stored audio index? No full download needed.
set -x
cd "$GITHUB_WORKSPACE"
mkdir -p out
LSQ() { python3 scripts/lsq.py "$1" "$HOME/.local/share" ; }
LSV() { python3 scripts/lsv.py "$1" "$2" "$HOME/.local/share" ; }
dump() {
  { echo "== $1"
    ENT=$(find "$HOME/.local/share" -name 'coptic-dictionary-v7.json' 2>/dev/null | head -1)
    echo "entries_file=$ENT"
    if [ -n "$ENT" ]; then
      echo "entries_count=$(jq -r 'length' "$ENT" 2>/dev/null)"
      echo "entries_audio_ids=$(jq -r '[.[]|select(.audioUrl)|(.audioId // .id)]|unique|length' "$ENT" 2>/dev/null)"
      echo "entries_audio_rows=$(jq -r '[.[]|select(.audioUrl)]|length' "$ENT" 2>/dev/null)"
      echo "entries_sample=$(jq -r '[.[]|select(.audioUrl)|(.audioId // .id)][0:4]|@tsv' "$ENT" 2>/dev/null)"
      echo "entries_size=$(stat -c %s "$ENT" 2>/dev/null)"
    fi
    echo "index_len=$(LSQ '@coptic/audio_index_v6' | jq -r '.len // 0')"
    echo "pending_len=$(LSQ '@coptic/pending_audio_queue_v4' | jq -r '.len // 0')"
    echo "index_sample=$(LSV '@coptic/audio_index_v6' 4)"
    echo "pending_sample=$(LSV '@coptic/pending_audio_queue_v4' 4)"
  } >> out/diag.txt 2>&1
  tail -10 out/diag.txt
}
find "$HOME/.local/share" -maxdepth 3 -type d | head -20 >> out/diag.txt
./coptic-dictionary-linux > out/app-1.log 2>&1 &
sleep 150
scrot out/diag-1-running.png
xdotool mousemove 43 45 click 1; sleep 3; scrot out/diag-2-sheet-first-launch.png
dump after-first-launch
PORT=$(ls "$HOME/.local/share/com.khmi.copticdictionary.desktop/localstorage" 2>/dev/null | grep -o '127\.0\.0\.1_[0-9]*' | head -1 | sed 's/.*_//')
echo "port=$PORT" | tee -a out/diag.txt
if [ -n "$PORT" ]; then
  for p in /assets/dictionary.seed.meta.json /dictionary.seed.meta.json /assets/assets/dictionary.seed.meta.json; do
    code=$(curl -s -m 5 -o /tmp/sm.json -w '%{http_code}' "http://127.0.0.1:$PORT$p")
    echo "seed_meta $p -> $code" | tee -a out/diag.txt
    [ "$code" = 200 ] && cp /tmp/sm.json "out/served-seed-meta.json" && cat /tmp/sm.json | tee -a out/diag.txt && break
  done
fi
pkill -f "$GITHUB_WORKSPACE/coptic-dictionary-linux"; sleep 6
./coptic-dictionary-linux > out/app-2.log 2>&1 &
sleep 35
xdotool mousemove 43 45 click 1; sleep 3; scrot out/diag-3-sheet-relaunch.png
dump after-relaunch
pkill -f "$GITHUB_WORKSPACE/coptic-dictionary-linux"; sleep 2
echo DIAG_DONE | tee -a out/diag.txt
