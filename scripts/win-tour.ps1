$ErrorActionPreference = 'Continue'
# Real Windows app tour at 1920x1080: scripted clicks, gdigrab recording, timeline log.
mkdir out -Force | Out-Null
$VER = if ($env:VERSION) { $env:VERSION } else { "1.0.34" }
$PROBE = ($env:PROBE -eq '1')
$OY = 38; $CY = 19
choco install ffmpeg -y --no-progress 2>&1 | Select-Object -Last 2
$ffm = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
"ffmpeg: $ffm" | Tee-Object out\ffmpeg.txt
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*win-x64.zip" -O win.zip --clobber
Expand-Archive win.zip -DestinationPath win -Force
$exe = (Resolve-Path "win\Coptic Khmi-win32-x64\Coptic Khmi.exe").Path
$DATA = Join-Path $env:APPDATA "com.khmi.copticdictionary.desktop"
$TOTAL = 15022
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System; using System.Runtime.InteropServices;
public class W {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)] public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmDeviceName;
    public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra; public int dmFields;
    public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
    public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmFormName;
    public short dmLogPixels; public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency, dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight; }
  [DllImport("user32.dll")] public static extern bool EnumDisplaySettings(string d, int m, ref DEVMODE dm);
  [DllImport("user32.dll")] public static extern int ChangeDisplaySettings(ref DEVMODE dm, int f);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(int f, int dx, int dy, int d, int e);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);
}
'@
$dm = New-Object W+DEVMODE; $dm.dmSize=[int16][System.Runtime.InteropServices.Marshal]::SizeOf($dm)
[void][W]::EnumDisplaySettings($null,-1,[ref]$dm)
$dm.dmPelsWidth=1920; $dm.dmPelsHeight=1080; $dm.dmFields=0x180000
[void][W]::ChangeDisplaySettings([ref]$dm, 0)
Start-Sleep 3
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
"bounds: $($bounds.Width)x$($bounds.Height)" | Tee-Object out\res.txt
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("out\$name.png"); $g.Dispose(); $b.Dispose()
}
function Click($x,$y) { [W]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 350; [W]::mouse_event(2,0,0,0,0); Start-Sleep -Milliseconds 80; [W]::mouse_event(4,0,0,0,0) }
function CT($x,$y) { Click $x ($y - $OY) }
function CB($x,$y) { Click $x $y }
function CC($x,$y) { Click $x ($y - $CY) }
function Full {
  $p = Get-Process | Where-Object { $_.MainWindowTitle -ne "" -and $_.ProcessName -like "Coptic*" } | Select-Object -First 1
  if ($p) { [W]::ShowWindow($p.MainWindowHandle, 1) | Out-Null; [W]::SetWindowPos($p.MainWindowHandle, [IntPtr](-1), 0, 0, 1920, 1080, 0x40) | Out-Null; [W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null }
}
function Paste($text) { Set-Clipboard -Value $text; Start-Sleep -Milliseconds 300; [System.Windows.Forms.SendKeys]::SendWait("^v") }
$WORD = -join ([char[]](0x2C81,0x2C85,0x2C81,0x2CA1,0x2C8F))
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
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = "--remote-debugging-port=9222 --remote-debugging-address=127.0.0.1"
Start-Process $exe
$deadline = (Get-Date).AddMinutes(15)
while ((Get-Date) -lt $deadline) { if (Test-Path (Join-Path $DATA "notification-schedule.json")) { break }; Start-Sleep 5 }
Start-Sleep 10
$ok = $false
Full; Start-Sleep 3; Full; Start-Sleep 3
Set-Content out\dl-timeline.txt ""
$DL0 = Get-Date
$dlrec = Start-Process $ffm -ArgumentList "-y -f gdigrab -framerate 5 -video_size 1920x1080 -i desktop -c:v libx264 -preset ultrafast -crf 26 -pix_fmt yuv420p -movflags frag_keyframe+empty_moov out\dl.mp4" -PassThru -RedirectStandardError out\dl-rec.log -WindowStyle Hidden
Start-Sleep 3
CT 1884 108; Start-Sleep 2; CT 150 208; Start-Sleep 3
Shot "s-00a-dlsheet"
$CAP = if ($PROBE) { 0 } elseif ($env:CAP_MIN) { [int]$env:CAP_MIN } else { 45 }
for ($m=1; $m -le $CAP; $m++) {
  $st = AudioState
  if ($st) { Write-Output ("min=$m audio_index=" + $st.ai + " pending=" + $st.pq) } else { Write-Output "cdp state unavailable" }
  if ($st -and $st.ai -ge $TOTAL -and $st.pq -eq 0) { $ok = $true; break }
  Start-Sleep 60
}
$st = AudioState
if ($ok) { "AUDIO_COMPLETE audio_index=$($st.ai) pending=$($st.pq)" | Tee-Object out\audio-complete.txt } else { "AUDIO_INCOMPLETE last=$($st.ai) pending=$($st.pq)" | Tee-Object out\audio-complete.txt }
Add-Content out\dl-timeline.txt ("dl_secs=" + [int]((Get-Date) - $DL0).TotalSeconds)
Shot "s-00b-dl-end"
Start-Sleep 3
Stop-Process -Id $dlrec.Id -ErrorAction SilentlyContinue
Start-Sleep 3
CT 36 276; Start-Sleep 3
Full; Start-Sleep 3
Shot "s-00-home"
Set-Content out\timeline.txt ""
$T0 = Get-Date
function Beat($n) { Add-Content out\timeline.txt ("{0} {1}" -f [int]((Get-Date) - $T0).TotalSeconds, $n) }
$rec = Start-Process $ffm -ArgumentList "-y -f gdigrab -framerate 30 -video_size 1920x1080 -i desktop -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -t 235 out\tour.mp4" -PassThru -RedirectStandardError out\rec.log -WindowStyle Hidden
Start-Sleep 4
Beat intro
Start-Sleep 6
Beat search
CT 960 324; Start-Sleep 2
Paste $WORD; Start-Sleep 4
Shot "s-01-typed"
Beat results
CT 960 450; Start-Sleep 4
Shot "s-02-word"
Beat wordpage
CB 960 854; Start-Sleep 3
Shot "s-03-audio"
CB 1660 991; Start-Sleep 2
Shot "s-04-save"
Beat learn
CT 1886 121; Start-Sleep 2
Shot "s-05-closed"
CT 1884 108; Start-Sleep 2; Shot "s-06-drawer"
CT 150 278; Start-Sleep 6; Shot "s-07-learn"
Beat bible
CT 1884 108; Start-Sleep 2; CT 150 348; Start-Sleep 6; Shot "s-08-bible"
Beat training
CT 1884 108; Start-Sleep 2; CT 150 487; Start-Sleep 6; Shot "s-09-training"
Beat favorites
CT 1884 108; Start-Sleep 2; CT 150 556; Start-Sleep 6; Shot "s-10-fav"
Beat history
CT 1884 108; Start-Sleep 2; CT 150 625; Start-Sleep 6; Shot "s-11-history"
Beat sync
CT 1884 108; Start-Sleep 2; CT 150 208; Start-Sleep 3
Shot "s-12-sheet"
CT 45 105; Start-Sleep 10
Shot "s-13-sheet-after"
Beat confirm
CB 960 1024; Start-Sleep 4
Shot "s-14-confirm"
CC 1039 649; Start-Sleep 2
Shot "s-15-cancel"
[System.Windows.Forms.SendKeys]::SendWait("{ESC}"); Start-Sleep 2
Shot "s-15b-escape"
Click 960 100; Start-Sleep 2
Shot "s-15c-overlay"
CT 36 276; Start-Sleep 2
Shot "s-16-home"
Beat offline
netsh advfirewall firewall add rule name="khmi-qa-block" dir=out action=block program="$exe" | Out-Null
$wv = @(Get-ChildItem "C:\Program Files (x86)\Microsoft\EdgeWebView\Application" -Recurse -Filter msedgewebview2.exe -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
$i = 0; foreach ($w in $wv) { $i++; netsh advfirewall firewall add rule name="khmi-qa-block-wv$i" dir=out action=block program="$w" | Out-Null }
$psx = (Get-Command powershell.exe).Source
netsh advfirewall firewall add rule name="khmi-qa-block-ps" dir=out action=block program="$psx" | Out-Null
try { Invoke-WebRequest -Uri https://github.com -TimeoutSec 8 -UseBasicParsing | Out-Null; "offline: powershell still reached github" | Tee-Object out\offline-check.txt } catch { "offline: github unreachable" | Tee-Object out\offline-check.txt }
Beat reopen
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
Get-Process -Name msedgewebview2 -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep 4
Start-Process $exe
Start-Sleep 25; Full; Start-Sleep 20; Full
Shot "s-17-offline-home"
Beat offline_sheet
CT 45 105; Start-Sleep 16
Shot "s-18-offline-sheet"
Beat offline_label
CB 960 1024; Start-Sleep 4
Shot "s-19-offline-confirm"
CC 1039 649; Start-Sleep 2; [System.Windows.Forms.SendKeys]::SendWait("{ESC}"); Start-Sleep 2
CT 36 276; Start-Sleep 2
Beat offline_search
CT 960 324; Start-Sleep 2
Paste $WORD; Start-Sleep 5
Shot "s-20-offline-search"
Beat outro
Start-Sleep 6
Beat end
Wait-Process -Id $rec.Id -Timeout 120 -ErrorAction SilentlyContinue
netsh advfirewall firewall delete rule name="khmi-qa-block" | Out-Null
for ($j=1; $j -le $wv.Count; $j++) { netsh advfirewall firewall delete rule name="khmi-qa-block-wv$j" | Out-Null }
netsh advfirewall firewall delete rule name="khmi-qa-block-ps" | Out-Null
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
Get-Content out\timeline.txt
Write-Output "TOUR_WIN_DONE"
