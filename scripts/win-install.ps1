$ErrorActionPreference = 'Continue'
# Real Windows zip install: Edge -> short link -> download -> Explorer extract -> run. 30 fps, gdigrab.
mkdir out -Force | Out-Null
choco install ffmpeg -y --no-progress 2>&1 | Select-Object -Last 2
$ffm = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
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
function Click($x,$y) { [W]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 400; [W]::mouse_event(2,0,0,0,0); Start-Sleep -Milliseconds 80; [W]::mouse_event(4,0,0,0,0) }
function Keys($k) { [System.Windows.Forms.SendKeys]::SendWait($k) }
function TypeSlow($t) { foreach ($c in $t.ToCharArray()) { $s = [string]$c; if ('+^%~(){}[]'.Contains($s)) { $s = "{$s}" }; Keys $s; Start-Sleep -Milliseconds 80 } }

Set-Content out\timeline.txt ""
$T0 = Get-Date
function Beat($n) { Add-Content out\timeline.txt ("{0} {1}" -f [int]((Get-Date) - $T0).TotalSeconds, $n) }
function FindEl($names, $timeout=20) {
  $root = [System.Windows.Automation.AutomationElement]::RootElement
  $end = (Get-Date).AddSeconds($timeout)
  while ((Get-Date) -lt $end) {
    foreach ($n in $names) {
      $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $n)
      $e = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
      if ($e) { $r = $e.Current.BoundingRectangle; if ($r.Width -gt 0) { return @{ x=[int]($r.X+$r.Width/2); y=[int]($r.Y+$r.Height/2); name=$n } } }
    }
    Start-Sleep 1
  }
  return $null
}
function FindLike($pat, $timeout=15) {
  $root = [System.Windows.Automation.AutomationElement]::RootElement
  $end = (Get-Date).AddSeconds($timeout)
  while ((Get-Date) -lt $end) {
    $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    foreach ($e in $all) { try { $n = $e.Current.Name; if ($n -like $pat) { $r = $e.Current.BoundingRectangle; if ($r.Width -gt 0 -and $r.Y -gt 150) { return @{ x=[int]($r.X+$r.Width/2); y=[int]($r.Y+$r.Height/2); name=$n } } } } catch {} }
    Start-Sleep 1
  }
  return $null
}
function RClick($x,$y) { [W]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 500; [W]::mouse_event(8,0,0,0,0); Start-Sleep -Milliseconds 80; [W]::mouse_event(16,0,0,0,0) }
function DClick($x,$y) { [W]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 500; Click $x $y; Start-Sleep -Milliseconds 150; [W]::mouse_event(2,0,0,0,0); Start-Sleep -Milliseconds 60; [W]::mouse_event(4,0,0,0,0) }
$DL = Join-Path $env:USERPROFILE "Downloads"
mkdir $DL -Force | Out-Null
Remove-Item "$DL\*" -Recurse -Force -ErrorAction SilentlyContinue
(New-Object -ComObject Shell.Application).MinimizeAll()
Start-Sleep 2
$rec = Start-Process $ffm -ArgumentList "-y -f gdigrab -framerate 30 -video_size 1920x1080 -i desktop -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -r 30 -flush_packets 1 -t 420 out\install.mkv" -PassThru -RedirectStandardError out\rec.log -WindowStyle Hidden
Start-Sleep 4
Beat start_desktop
Shot "w01-desktop"
$edge = (Get-Command msedge -ErrorAction SilentlyContinue).Source
if (-not $edge) { $edge = "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" }
Start-Process $edge -ArgumentList "--user-data-dir=$env:TEMP\edgeprof --no-first-run --no-default-browser-check --start-maximized https://github.com/abr429701-oss/coptic-khmi-updates/releases/tag/v1.0.34"
Start-Sleep 12
Beat browser_open
Shot "w02-edge"
Keys "^l"; Start-Sleep 1
Beat type_link
TypeSlow "https://is.gd/khmi_windows"
Start-Sleep 1
Shot "w03-typed"
Keys "{ENTER}"
Start-Sleep 4
Beat download_started
Shot "w04-after-enter"
for ($i=0; $i -lt 60; $i++) { $z = Get-ChildItem $DL -Filter *.zip -ErrorAction SilentlyContinue | Select-Object -First 1; $part = Get-ChildItem $DL -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.crdownload','.partial','.tmp' }; if ($z -and -not $part) { break }; Start-Sleep 2 }
Beat download_done
Get-ChildItem $DL | Format-Table Name, Length | Out-String | Tee-Object out\downloads-ls.txt
Shot "w05-downloaded"
Start-Sleep 3
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 2
$zip = (Get-ChildItem $DL -Filter *.zip | Select-Object -First 1).FullName
Start-Process explorer.exe -ArgumentList "`"$DL`""
Start-Sleep 12
Keys "#{UP}"; Start-Sleep 3
Beat explorer_open
Shot "w06-explorer"
$zn = [System.IO.Path]::GetFileName($zip)
$f = FindEl @($zn, [System.IO.Path]::GetFileNameWithoutExtension($zip)) 20
"zip item: $($f | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt
if ($f) {
  Click $f.x $f.y; Start-Sleep 2
  Beat zip_selected
  Shot "w07-selected"
  RClick $f.x $f.y; Start-Sleep 3
  Beat context_menu
  Shot "w08-context"
  $m = FindEl @("Extract All...","Extract All","Extract all...","Extract all") 10
  "extract item: $($m | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt -Append
  if ($m) {
    [W]::SetCursorPos($m.x,$m.y); Start-Sleep 1
    Shot "w09-hover-extract"
    Click $m.x $m.y; Start-Sleep 4
    Beat extract_dialog
    Shot "w10-extract-dialog"
    $b = FindEl @("Extract") 10
    "extract button: $($b | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt -Append
    if ($b) { Click $b.x $b.y; Start-Sleep 12; Beat extracted; Shot "w11-extracted" }
  }
}
Start-Sleep 2
$fo = FindLike "*win32-x64*" 15
"folder: $($fo | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt -Append
if ($fo) {
  Click $fo.x $fo.y; Start-Sleep 1
  Keys "{ENTER}"; Start-Sleep 4
  Beat folder_open
  Shot "w12-folder"
  $ex = FindLike "Coptic Khmi*.exe" 15; if (-not $ex) { $ex = FindLike "Coptic Khmi" 5 }
  "exe: $($ex | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt -Append
  if ($ex) {
    Click $ex.x $ex.y; Start-Sleep 2
    Beat exe_selected
    Shot "w13-exe"
    Keys "{ENTER}"; Start-Sleep 3
    Beat app_launching
    Shot "w14-launch"
    Start-Sleep 3
    $mi = FindEl @("More info") 10
    "moreinfo: $($mi | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt -Append
    if ($mi) {
      Beat smartscreen
      Start-Sleep 3
      Click $mi.x $mi.y; Start-Sleep 2
      Beat more_info
      Shot "w14b-moreinfo"
      $ra = FindEl @("Run anyway") 10
      "runanyway: $($ra | ConvertTo-Json -Compress)" | Tee-Object out\ui.txt -Append
      if ($ra) { Start-Sleep 2; Click $ra.x $ra.y; Beat run_anyway }
    }
    Start-Sleep 12
    $ap = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.ProcessName -like "Coptic*" } | Select-Object -First 1
    "app proc: $($ap.ProcessName) $($ap.MainWindowHandle)" | Tee-Object out\ui.txt -Append
    if ($ap) { [void][W]::SetForegroundWindow($ap.MainWindowHandle); Start-Sleep 1; [void][W]::ShowWindow($ap.MainWindowHandle, 3) }
    Start-Sleep 3
    Beat app_maximized
    Shot "w15-launch2"
    Start-Sleep 14
    Beat app_ready
    Shot "w16-ready"
  }
}
Start-Sleep 3
Shot "w17-end"
Get-ChildItem $DL -Recurse -Depth 3 | Select-Object FullName | Out-String | Tee-Object out\tree.txt
Start-Sleep 6
Stop-Process -Id $rec.Id -ErrorAction SilentlyContinue
Get-Content out\timeline.txt
"INSTALL_WIN_PROBE_DONE"
