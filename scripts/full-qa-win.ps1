$ErrorActionPreference = 'Continue'
mkdir out -Force | Out-Null
$VER = if ($env:VERSION) { $env:VERSION } else { "1.0.29" }
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*win-x64.zip" -O win.zip --clobber
Expand-Archive win.zip -DestinationPath win -Force
$exe = (Resolve-Path "win\Coptic Khmi-win32-x64\Coptic Khmi.exe").Path
Write-Output "exe: $exe"
$DATA = Join-Path $env:APPDATA "com.khmi.copticdictionary.desktop"
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("out\$name.png"); $g.Dispose(); $b.Dispose()
}
function OggCount { return (Get-ChildItem -Path $DATA -Filter *.ogg -Recurse -ErrorAction SilentlyContinue).Count }
Start-Process $exe
$deadline = (Get-Date).AddMinutes(15)
while ((Get-Date) -lt $deadline) { if (Test-Path (Join-Path $DATA "notification-schedule.json")) { break }; Start-Sleep 5 }
Copy-Item (Join-Path $DATA "notification-schedule.json") out\schedule-synced.json -ErrorAction SilentlyContinue
try { $s = Get-Content out\schedule-synced.json -Raw | ConvertFrom-Json; Write-Output ("sched items: " + @($s.items).Count + " types: " + (@($s.items | ForEach-Object { $_.type } | Select-Object -Unique) -join ",")) } catch { Write-Output "NO_SCHED_FILE" }
$deadline = (Get-Date).AddMinutes(60)
do { $n = OggCount; Write-Output "ogg=$n"; if ($n -ge 15022) { break }; Start-Sleep 10 } while ((Get-Date) -lt $deadline)
"final ogg count: $n" | Tee-Object out\audio-count.txt
Start-Sleep 5
Shot "qa-1-audio-complete"
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
Start-Sleep 4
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
netsh advfirewall firewall add rule name="khmi-qa-block" dir=out action=block program="$exe" | Out-Null
Start-Process $exe
Start-Sleep 55
$n2 = OggCount
"offline ogg count: $n2" | Tee-Object out\offline-count.txt
Shot "qa-3-offline-home"
Stop-Process -Name "Coptic Khmi" -Force -ErrorAction SilentlyContinue
netsh advfirewall firewall delete rule name="khmi-qa-block" | Out-Null
Write-Output "QA_WIN_DONE"
