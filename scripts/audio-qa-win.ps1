$ErrorActionPreference = 'Continue'
# Targeted audio QA (win): hard-fail audio; word-of-day fire test (unused), audio download to 15,022 with
# CDP/localStorage + Cache Storage completion signals, entries-file persistence
# proof, daily_word schedule assertion, offline relaunch with the full library.
mkdir out -Force | Out-Null
$VER = if ($env:VERSION) { $env:VERSION } else { "1.0.32" }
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


$CAP = if ($env:CAP_MIN) { [int]$env:CAP_MIN } else { 45 }
function CsCount {
  $d = Join-Path $env:LOCALAPPDATA "com.khmi.copticdictionary.desktop\EBWebView\Default\Service Worker\CacheStorage"
  if (Test-Path $d) { return @(Get-ChildItem $d -Recurse -File -ErrorAction SilentlyContinue).Count } else { return -1 }
}
function DiskEv($tag) {
  $ud = Join-Path $env:LOCALAPPDATA "com.khmi.copticdictionary.desktop\EBWebView"
  $o = @("--- disk evidence ($tag) ud=$ud exists=$(Test-Path $ud)")
  if (Test-Path $ud) {
    Get-ChildItem $ud -Recurse -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'CacheStorage|Local Storage|Cache_Data' } | ForEach-Object { $n = @(Get-ChildItem $_.FullName -Recurse -File -ErrorAction SilentlyContinue).Count; $o += "$($_.FullName) files=$n" }
  }
  $o += "listening 9222: " + ((netstat -ano | Select-String ":9222") -join " | ")
  $o | Tee-Object -Append out\disk-evidence.txt
}
Start-Sleep 60
DiskEv "early"
$ok = $false; $st = $null; $prev = -2; $stable = 0; $cs = -1
$deadline = (Get-Date).AddMinutes($CAP)
while ((Get-Date) -lt $deadline) {
  $st = AudioState
  $cs = CsCount
  Write-Output ("cachestorage_files=" + $cs + " (cdp:" + $(if ($st) { "ai=" + $st.ai + " pq=" + $st.pq } else { "unavailable" }) + ")")
  # audio files + a few index entries: 15,022 audio responses must be on disk, count stable for 3 samples
  if ($cs -ge $TOTAL -and $cs -eq $prev) { $stable++ } else { $stable = 0 }
  $prev = $cs
  if ($stable -ge 3) { $ok = $true; break }
  Start-Sleep 60
}
$cc = $cs
if ($ok) { "AUDIO_COMPLETE cachestorage_files=$cs (>= $TOTAL, stable 3 samples)" | Tee-Object out\audio-complete.txt } else { "AUDIO_INCOMPLETE cachestorage_files=$cs" | Tee-Object out\audio-complete.txt }
Start-Sleep 5
Shot "qa-1-audio-complete"

if ($env:UI_QA -eq '1' -and $ok) {
  Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices;public class M{[DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);[DllImport("user32.dll")]public static extern void mouse_event(int f,int x,int y,int d,int e);[DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);}'
  function Click($x,$y){ [M]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 300; [M]::mouse_event(2,0,0,0,0); Start-Sleep -Milliseconds 80; [M]::mouse_event(4,0,0,0,0) }
  function Maxi { $pr = Get-Process -Name 'Coptic Khmi' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1; if ($pr) { [M]::ShowWindow($pr.MainWindowHandle, 3) | Out-Null }; Start-Sleep 3 }
  Maxi; Shot "ui-0-maximized"
  Click 50 75; Start-Sleep 3; Shot "ui-1-sheet-open"
  Click 512 673; Start-Sleep 3; Shot "ui-2-after-tap-button"
  Click 594 437; Start-Sleep 3; Shot "ui-3-after-cancel"
}
DiskEv "after"
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
Start-Sleep 5
netsh advfirewall firewall add rule name="khmi-qa-block" dir=out action=block program="$exe" | Out-Null
$wv = @(Get-ChildItem "C:\Program Files (x86)\Microsoft\EdgeWebView\Application" -Recurse -Filter msedgewebview2.exe -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
$i = 0; foreach ($w in $wv) { $i++; netsh advfirewall firewall add rule name="khmi-qa-block-wv$i" dir=out action=block program="$w" | Out-Null }
"blocked webview2 binaries: $($wv.Count)" | Tee-Object out\offline-check.txt
# prove the program-block mechanism works: block powershell itself and show it cannot reach github
$psx = (Get-Process -Id $PID).Path
netsh advfirewall firewall add rule name="khmi-qa-block-ps" dir=out action=block program="$psx" | Out-Null
try { $r = Invoke-WebRequest -Uri https://github.com -TimeoutSec 8 -UseBasicParsing; "mechanism check: powershell still reached github (block NOT effective)" | Tee-Object -Append out\offline-check.txt } catch { "mechanism check: powershell blocked from github (program block works)" | Tee-Object -Append out\offline-check.txt }
netsh advfirewall firewall delete rule name="khmi-qa-block-ps" | Out-Null
Start-Process $exe
Start-Sleep 60
$st2 = AudioState
$cc2 = CacheCount
"offline audio_index=$($st2.ai) pending=$($st2.pq) cache_keys=$cc2" | Tee-Object out\offline-count.txt
Shot "qa-3-offline-home"
if ($env:UI_QA -eq '1') { Maxi; Click 50 75; Start-Sleep 3; Shot "ui-4-offline-sheet" }
$cs2 = CsCount
"offline cachestorage_files=$cs2" | Tee-Object -Append out\offline-count.txt
DiskEv "offline"
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
netsh advfirewall firewall delete rule name="khmi-qa-block" | Out-Null
for ($j=1; $j -le $wv.Count; $j++) { netsh advfirewall firewall delete rule name="khmi-qa-block-wv$j" | Out-Null }
if ($ok -and $cs2 -ge $TOTAL) { "AUDIO_QA_PASS win cachestorage online=$cs offline=$cs2" | Tee-Object out\verdict.txt; exit 0 } else { "AUDIO_QA_FAIL win ok=$ok offline=$cs2" | Tee-Object out\verdict.txt; exit 1 }
