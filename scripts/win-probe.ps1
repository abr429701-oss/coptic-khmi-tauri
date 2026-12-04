$ErrorActionPreference = 'Continue'
mkdir out -Force | Out-Null
$VER = if ($env:VERSION) { $env:VERSION } else { "1.0.34" }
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
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool r);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
'@
$modes = @()
for ($i=0; $i -lt 200; $i++) { $dm = New-Object W+DEVMODE; $dm.dmSize=[int16][System.Runtime.InteropServices.Marshal]::SizeOf($dm); if (-not [W]::EnumDisplaySettings($null,$i,[ref]$dm)) { break }; $modes += "$($dm.dmPelsWidth)x$($dm.dmPelsHeight)@$($dm.dmBitsPerPel)/$($dm.dmDisplayFrequency)" }
($modes | Sort-Object -Unique) -join "`n" | Set-Content out\modes.txt
$dm = New-Object W+DEVMODE; $dm.dmSize=[int16][System.Runtime.InteropServices.Marshal]::SizeOf($dm)
[void][W]::EnumDisplaySettings($null,-1,[ref]$dm)
"current: $($dm.dmPelsWidth)x$($dm.dmPelsHeight)" | Tee-Object out\res.txt
$dm.dmPelsWidth=1920; $dm.dmPelsHeight=1080; $dm.dmFields=0x180000
$r = [W]::ChangeDisplaySettings([ref]$dm, 0)
"change result: $r" | Tee-Object -Append out\res.txt
Start-Sleep 3
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
"bounds: $($bounds.Width)x$($bounds.Height)" | Tee-Object -Append out\res.txt
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $p = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(170,255,255,0)), 1
  $f = New-Object System.Drawing.Font "Arial", 10
  $br = [System.Drawing.Brushes]::Yellow
  for ($x=0; $x -lt $bounds.Width; $x+=100) { $g.DrawLine($p,$x,0,$x,$bounds.Height); if ($x % 200 -eq 0) { $g.DrawString("$x",$f,$br,$x+2,2) } }
  for ($y=0; $y -lt $bounds.Height; $y+=100) { $g.DrawLine($p,0,$y,$bounds.Width,$y); if ($y % 200 -eq 100) { $g.DrawString("$y",$f,$br,2,$y+2) } }
  $b.Save("out\$name.png"); $g.Dispose(); $b.Dispose()
}
function Click($x,$y) { [W]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 200; [W]::mouse_event(2,0,0,0,0); Start-Sleep -Milliseconds 80; [W]::mouse_event(4,0,0,0,0) }
gh release download "v$VER" --repo abr429701-oss/coptic-khmi-tauri --pattern "*win-x64.zip" -O win.zip --clobber
Expand-Archive win.zip -DestinationPath win -Force
$exe = (Resolve-Path "win\Coptic Khmi-win32-x64\Coptic Khmi.exe").Path
$proc = Start-Process $exe -PassThru
Start-Sleep 45
$p = Get-Process | Where-Object { $_.MainWindowTitle -ne "" -and $_.ProcessName -like "Coptic*" } | Select-Object -First 1
"win: $($p.ProcessName) '$($p.MainWindowTitle)' handle $($p.MainWindowHandle)" | Tee-Object -Append out\res.txt
if ($p) { [W]::ShowWindow($p.MainWindowHandle, 3) | Out-Null; [W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; $rc = New-Object W+RECT; [void][W]::GetWindowRect($p.MainWindowHandle,[ref]$rc); "rect: $($rc.L),$($rc.T),$($rc.R),$($rc.B)" | Tee-Object -Append out\res.txt }
Start-Sleep 3
Shot "p0-home"
Click 960 264; Start-Sleep 2
Set-Clipboard -Value "ⲁⲅⲁⲡⲏ"
[System.Windows.Forms.SendKeys]::SendWait("^v"); Start-Sleep 4
Shot "p1-typed"
Click 960 390; Start-Sleep 3
Shot "p2-word"
Write-Output "WIN_PROBE_DONE"
