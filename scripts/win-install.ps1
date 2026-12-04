$ErrorActionPreference = 'Continue'
# Real Windows zip install: Edge -> short link -> download -> Explorer extract -> run. 30 fps, gdigrab.
mkdir out -Force | Out-Null
choco install ffmpeg -y --no-progress 2>&1 | Select-Object -Last 2
$ffm = (Get-Command ffmpeg -ErrorAction SilentlyContinue).Source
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
function TypeSlow($t) { foreach ($c in $t.ToCharArray()) { $s = [string]$c; if ('+^%~(){}[]'.Contains($s)) { $s = "{$s}" }; Keys $s; Start-Sleep -Milliseconds 120 } }
Set-Content out\timeline.txt ""
$T0 = Get-Date
function Beat($n) { Add-Content out\timeline.txt ("{0} {1}" -f [int]((Get-Date) - $T0).TotalSeconds, $n) }
$DL = Join-Path $env:USERPROFILE "Downloads"
mkdir $DL -Force | Out-Null
Remove-Item "$DL\*" -Recurse -Force -ErrorAction SilentlyContinue
$rec = Start-Process $ffm -ArgumentList "-y -f gdigrab -framerate 30 -video_size 1920x1080 -i desktop -c:v libx264 -preset ultrafast -crf 20 -pix_fmt yuv420p -t 420 out\install.mp4" -PassThru -RedirectStandardError out\rec.log -WindowStyle Hidden
Start-Sleep 4
Beat start_desktop
Shot "w01-desktop"
$edge = (Get-Command msedge -ErrorAction SilentlyContinue).Source
if (-not $edge) { $edge = "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" }
Start-Process $edge -ArgumentList "--user-data-dir=$env:TEMP\edgeprof --no-first-run --no-default-browser-check --start-maximized about:blank"
Start-Sleep 8
Beat browser_open
Shot "w02-edge"
Keys "^l"; Start-Sleep 1
Beat type_link
TypeSlow "is.gd/khmi_windows"
Start-Sleep 1
Shot "w03-typed"
Keys "{ENTER}"
Start-Sleep 5
Beat download_started
Shot "w04-after-enter"
for ($i=0; $i -lt 40; $i++) { $z = Get-ChildItem $DL -Filter *.zip -ErrorAction SilentlyContinue | Select-Object -First 1; if ($z -and -not (Get-ChildItem $DL -Filter *.crdownload,*.partial,*.tmp -ErrorAction SilentlyContinue)) { break }; Start-Sleep 2 }
Get-ChildItem $DL | Format-Table Name, Length | Out-String | Tee-Object out\downloads-ls.txt
Start-Sleep 2
Shot "w05-downloaded"
Keys "^j"; Start-Sleep 3
Beat downloads_list
Shot "w06-edge-downloads"
Start-Sleep 3
Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 2
$zip = (Get-ChildItem $DL -Filter *.zip | Select-Object -First 1).FullName
Start-Process explorer.exe -ArgumentList "/select,`"$zip`""
Start-Sleep 6
Beat explorer_open
Shot "w07-explorer"
# probe: try the right-click menu with keyboard
Keys "+{F10}"; Start-Sleep 2
Beat context_menu
Shot "w08-context"
Set-Content out\rec-note.txt "context menu opened by Shift+F10"
Start-Sleep 3
Keys "{ESC}"; Start-Sleep 1
Shot "w09-after-esc"
Stop-Process -Id $rec.Id -ErrorAction SilentlyContinue
Get-Content out\timeline.txt
"INSTALL_WIN_PROBE_DONE"
