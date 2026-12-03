$ErrorActionPreference = 'Continue'
# Full QA (win): word-of-day fire test, audio download to 15,022 with
# CDP/localStorage + Cache Storage completion signals, entries-file persistence
# proof, daily_word schedule assertion, offline relaunch with the full library.
mkdir out -Force | Out-Null
$VER = if ($env:VERSION) { $env:VERSION } else { "1.0.30" }
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*win-x64.zip" -O win.zip --clobber
Expand-Archive win.zip -DestinationPath win -Force
$exe = (Resolve-Path "win\Coptic Khmi-win32-x64\Coptic Khmi.exe").Path
Write-Output "exe: $exe"
$DATA = Join-Path $env:APPDATA "com.khmi.copticdictionary.desktop"
$TOTAL = 15022
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("out\$name.png"); $g.Dispose(); $b.Dispose()
}

# --- CDP setup: WebView2 remote debugging + a node ws client ---
$cdpDir = Join-Path $env:TEMP "cdplib"
npm install --prefix $cdpDir ws --silent | Out-Null
@'
const http = require('http');
const WebSocket = require(process.env.CDP_WS_PATH || 'ws');
const expr = process.argv[2];
const awaitP = process.argv.includes('--await');
http.get('http://127.0.0.1:9222/json', res => {
  let b=''; res.on('data', c=>b+=c); res.on('end', () => {
    const pages = JSON.parse(b).filter(t => t.type === 'page' && t.url.startsWith('http'));
    if (!pages.length) { console.log('NO_PAGE'); process.exit(2); }
    const ws = new WebSocket(pages[0].webSocketDebuggerUrl, { maxPayload: 128*1024*1024 });
    ws.on('open', () => ws.send(JSON.stringify({ id: 1, method: 'Runtime.evaluate', params: { expression: expr, awaitPromise: awaitP, returnByValue: true } })));
    ws.on('message', m => {
      const r = JSON.parse(m);
      if (r.id !== 1) return;
      if (r.result && r.result.exceptionDetails) { console.log('EVAL_ERROR'); process.exit(3); }
      console.log(JSON.stringify(r.result && r.result.result ? r.result.result.value : null));
      ws.close(); process.exit(0);
    });
    ws.on('error', () => { console.log('WS_ERROR'); process.exit(4); });
  });
}).on('error', () => { console.log('HTTP_ERROR'); process.exit(5); });
setTimeout(() => { console.log('TIMEOUT'); process.exit(6); }, 30000);
'@ | Set-Content (Join-Path $env:TEMP "cdp.js") -Encoding ASCII
$env:CDP_WS_PATH = (Join-Path $cdpDir "node_modules\ws")
function CdpEval($expr, [switch]$Await) {
  $args2 = @((Join-Path $env:TEMP "cdp.js"), $expr); if ($Await) { $args2 += '--await' }
  return (& node $args2 2>$null | Select-Object -First 1)
}
function AudioState {
  $r = CdpEval "JSON.stringify({ai:(JSON.parse(localStorage.getItem('@coptic/audio_index_v6')||'[]')).length,pq:(JSON.parse(localStorage.getItem('@coptic/pending_audio_queue_v4')||'[]')).length})"
  try { return ($r | ConvertFrom-Json) } catch { return $null }
}
function CacheCount {
  $r = CdpEval "(async()=>{try{const c=await caches.open('coptic-audio-v4');return (await c.keys()).length}catch(e){return -1}})()" -Await
  try { return [int]$r } catch { return -1 }
}

$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = "--remote-debugging-port=9222"
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS += " --remote-debugging-address=127.0.0.1"
Start-Process $exe
$deadline = (Get-Date).AddMinutes(15)
while ((Get-Date) -lt $deadline) { if (Test-Path (Join-Path $DATA "notification-schedule.json")) { break }; Start-Sleep 5 }
Copy-Item (Join-Path $DATA "notification-schedule.json") out\schedule-synced.json -ErrorAction SilentlyContinue
try { $s = Get-Content out\schedule-synced.json -Raw | ConvertFrom-Json; Write-Output ("sched items: " + @($s.items).Count + " types: " + (@($s.items | ForEach-Object { $_.type } | Select-Object -Unique) -join ",")) } catch { Write-Output "NO_SCHED_FILE" }

# --- audio download: storage-based completion, cap 150 min ---
$deadline = (Get-Date).AddMinutes(150)
$done = $false
while ((Get-Date) -lt $deadline) {
  $st = AudioState
  if ($st) { Write-Output ("audio_index=" + $st.ai + " pending=" + $st.pq) } else { Write-Output "cdp state unavailable" }
  if ($st -and $st.ai -ge $TOTAL -and $st.pq -eq 0) { $done = $true; break }
  Start-Sleep 60
}
$cc = CacheCount
"cache_keys=$cc" | Tee-Object out\cache-count.txt
if ($done -and $cc -ge $TOTAL) { "AUDIO_COMPLETE audio_index=$($st.ai) pending=$($st.pq) cache_keys=$cc" | Tee-Object out\audio-complete.txt } else { "AUDIO_INCOMPLETE done=$done cache_keys=$cc" | Tee-Object out\audio-complete.txt }
CdpEval "(async()=>{const o={};for(let i=0;i<localStorage.length;i++){const k=localStorage.key(i);const v=localStorage.getItem(k)||'';o[k]=v.length<200?v:('[len '+v.length+']')}return JSON.stringify(o)})()" -Await | Set-Content out\localstorage-final.json -Encoding UTF8
Start-Sleep 5
Shot "qa-1-audio-complete"

# --- entries-file persistence proof (localStorage-quota regression fix) ---
$entFile = Join-Path $DATA "docs\coptic-dictionary-v7.json"
Get-ChildItem (Join-Path $DATA "docs") -ErrorAction SilentlyContinue | Format-Table Length,Name | Out-String | Tee-Object out\docs-after-download.txt
if (Test-Path $entFile) {
  $ec = & node -e "console.log(JSON.parse(require('fs').readFileSync(process.argv[1],'utf8')).length)" $entFile
  "entries file count: $ec" | Tee-Object out\entries-proof.txt
} else { "ENTRIES_FILE_MISSING" | Tee-Object out\entries-proof.txt }
Copy-Item (Join-Path $DATA "notification-schedule.json") out\schedule-after-download.json -ErrorAction SilentlyContinue
try { $s2 = Get-Content out\schedule-after-download.json -Raw | ConvertFrom-Json; "schedule types after download: " + (@($s2.items | Group-Object type | ForEach-Object { $_.Name + "x" + $_.Count }) -join " ") | Tee-Object out\daily-word-proof.txt } catch {}
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
Start-Sleep 4

# --- word-of-day fire test ---
$sched = Get-Content out\schedule-synced.json -Raw | ConvertFrom-Json
$fireAt = [double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) - 60000
$item = @{ id = "qa-fire-test-1"; type = "daily_word"; fireAt = $fireAt; title = "QA FIRE TEST"; body = "qa fire test body" }
$items = @($sched.items) + $item
@{ items = $items; shownIds = @($sched.shownIds) } | ConvertTo-Json -Depth 6 -Compress | Set-Content (Join-Path $DATA "notification-schedule.json") -Encoding UTF8
Start-Process $exe
Start-Sleep 40
Shot "qa-2-fire"
$after = Get-Content (Join-Path $DATA "notification-schedule.json") -Raw | ConvertFrom-Json
if (@($after.items | Where-Object { $_.id -eq "qa-fire-test-1" }).Count -eq 0) { "FIRE_PROOF: qa item removed, os_notify ran" | Tee-Object out\fire-proof.txt } else { "FIRE_FAIL: qa item still pending" | Tee-Object out\fire-proof.txt }
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
Start-Sleep 4

# --- offline relaunch (firewall block keeps loopback up) ---
netsh advfirewall firewall add rule name="khmi-qa-block" dir=out action=block program="$exe" | Out-Null
$fireAt2 = [double]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) - 60000
$seed2 = Get-Content (Join-Path $DATA "notification-schedule.json") -Raw | ConvertFrom-Json
$seed2.items += @{ id = "qa-fire-test-offline"; type = "daily_word"; fireAt = $fireAt2; title = "QA OFFLINE FIRE TEST"; body = "qa offline fire test body" }
$seed2 | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $DATA "notification-schedule.json") -Encoding UTF8
Start-Process $exe
Start-Sleep 55
$st2 = AudioState
$cc2 = CacheCount
"offline audio_index=$($st2.ai) pending=$($st2.pq) cache_keys=$cc2" | Tee-Object out\offline-count.txt
if (Test-Path $entFile) { $ec2 = & node -e "console.log(JSON.parse(require('fs').readFileSync(process.argv[1],'utf8')).length)" $entFile; "offline entries file count: $ec2" | Tee-Object -Append out\entries-proof.txt }
Copy-Item (Join-Path $DATA "notification-schedule.json") out\schedule-offline.json -ErrorAction SilentlyContinue
try { $s3 = Get-Content out\schedule-offline.json -Raw | ConvertFrom-Json; "schedule types offline: " + (@($s3.items | Group-Object type | ForEach-Object { $_.Name + "x" + $_.Count }) -join " ") | Tee-Object -Append out\daily-word-proof.txt } catch {}
try { $s4 = Get-Content out\schedule-offline.json -Raw | ConvertFrom-Json; if (@($s4.items | Where-Object { $_.id -eq "qa-fire-test-offline" }).Count -eq 0) { "OFFLINE_FIRE_PROOF: qa offline item removed with firewall block" | Tee-Object -Append out\fire-proof.txt } else { "OFFLINE_FIRE_FAIL" | Tee-Object -Append out\fire-proof.txt } } catch { "OFFLINE_FIRE_FAIL (read error)" | Tee-Object -Append out\fire-proof.txt }
Shot "qa-3-offline-home"
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
netsh advfirewall firewall delete rule name="khmi-qa-block" | Out-Null
Write-Output "QA_WIN_DONE"
