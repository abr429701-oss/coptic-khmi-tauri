#!/usr/bin/env bash
# usage: smoke.sh <outdir>   (app must already be running with KHMI_TEST_TOKEN=smoke)
set -u
OUT=$1; mkdir -p "$OUT"; B=http://127.0.0.1:47839; fail=0
chk(){ if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1 (got '$2' want '$3')"; fail=1; fi; }
for i in $(seq 1 60); do curl -s -o /dev/null $B/ && break; sleep 1; done
chk index-200 "$(curl -s -o /dev/null -w '%{http_code}' $B/)" 200
chk index-html "$(curl -s $B/ | grep -c '<html')" 1
chk spa-fallback "$(curl -s -o /dev/null -w '%{http_code}' $B/some/route)" 200
chk bible-ar "$(curl -s -o /dev/null -w '%{http_code}' $B/bible/ar/01-Genesis.json)" 200
chk bible-json "$(curl -s $B/bible/ar/01-Genesis.json | head -c1)" "["
chk bible-404 "$(curl -s -o /dev/null -w '%{http_code}' $B/bible/zz/none.json)" 404

chk fs-mkdir "$(curl -s "$B/__fs/mkdir?p=file:///docs/t1" | jq -cS .)" '{"ok":true}'
chk fs-write "$(curl -s -X POST --data 'hello' "$B/__fs/write?p=file:///docs/t1/a.txt" | jq -cS .)" '{"ok":true}'
chk fs-read "$(curl -s "$B/__fs/read?p=file:///docs/t1/a.txt")" hello
chk fs-info "$(curl -s "$B/__fs/info?p=file:///docs/t1/a.txt" | grep -o '"size":5')" '"size":5'
chk fs-ls "$(curl -s "$B/__fs/ls?p=file:///docs/t1" | jq -cS .)" '["a.txt"]'
chk fs-range "$(curl -s -H 'Range: bytes=1-3' "$B/__fs/file?p=file:///docs/t1/a.txt")" ell
chk fs-b64 "$(curl -s -X POST --data 'aGk=' "$B/__fs/write?p=file:///cache/b.bin&enc=base64" >/dev/null; curl -s "$B/__fs/read?p=file:///cache/b.bin")" hi
chk fs-badpath "$(curl -s -o /dev/null -w '%{http_code}' "$B/__fs/read?p=file:///docs/../x")" 500
chk fs-copy "$(curl -s "$B/__fs/copy?from=file:///docs/t1/a.txt&to=file:///docs/t1/c.txt" | jq -cS .)" '{"ok":true}'
chk fs-delete "$(curl -s "$B/__fs/delete?p=file:///docs/t1" | jq -cS .)" '{"ok":true}'
chk fs-gone "$(curl -s "$B/__fs/info?p=file:///docs/t1/a.txt" | jq -cS .)" '{"exists":false}'
br(){ curl -s -X POST -H 'x-khmi-token: smoke' -H 'content-type: application/json' --data "$2" "$B/__khmi/$1"; }
chk bridge-noauth "$(curl -s -o /dev/null -w '%{http_code}' -X POST $B/__khmi/background.getSettings)" 403
chk bridge-settings "$(br background.getSettings '[]' | jq -cS .)" '{"backgroundMode":false,"startAtLogin":false}'
chk bridge-bg-on "$(br background.setBackgroundMode '[true]' | jq -cS .)" '{"backgroundMode":true,"startAtLogin":false}'
chk bridge-hw "$(br background.registerHardwareId '["abc"]')" true
chk bridge-sched "$(br notifications.syncSchedule '[[{"id":"x","type":"retention","fireAt":9999999999999,"title":"t","body":"b"},{"bad":1}]]' | jq -cS .)" '{"accepted":1,"rejected":1}'
chk bridge-once "$(br notifications.showOnce '[{"id":"m1","title":"t","body":"b"}]' | jq -cS .)" '{"shown":true}'
chk bridge-dup "$(br notifications.showOnce '[{"id":"m1","title":"t","body":"b"}]' | jq -cS .)" '{"reason":"duplicate","shown":false}'
chk bridge-bg-off "$(br background.setBackgroundMode '[false]' | jq -cS .)" '{"backgroundMode":false,"startAtLogin":false}'
echo "failures=$fail"
exit $fail
