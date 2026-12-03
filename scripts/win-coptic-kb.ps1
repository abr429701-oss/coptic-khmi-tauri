$ErrorActionPreference = 'Continue'
mkdir out -Force | Out-Null
Invoke-WebRequest -Uri "https://is.gd/khmi_windows" -OutFile win.zip
Expand-Archive win.zip -DestinationPath win -Force
$exe = (Resolve-Path "win\Coptic Khmi-win32-x64\Coptic Khmi.exe").Path
Write-Output "exe: $exe"
Start-Process $exe
Start-Sleep 35
Add-Type -AssemblyName System.Drawing
$cs = @'
using System; using System.Runtime.InteropServices;
public class U32 {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int X, int Y, int cx, int cy, uint f);
}
'@
Add-Type -TypeDefinition $cs
$p = Get-Process -Name "Coptic Khmi" -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if ($p) { [U32]::SetWindowPos($p.MainWindowHandle, [IntPtr]::Zero, 0, 0, 0, 0, 1) | Out-Null; Write-Output "moved window $($p.MainWindowHandle)" } else { Write-Output "WINDOW NOT FOUND" }
Start-Sleep 2
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap 1920, 1080
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("out\$name.png")
  $g.Dispose(); $b.Dispose()
}
function Click($x, $y) {
  [U32]::SetCursorPos($x, $y) | Out-Null
  Start-Sleep -Milliseconds 250
  [U32]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero)
  Start-Sleep -Milliseconds 90
  [U32]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
}
Shot "ck-0-home"
Click 95 292
Start-Sleep 2
Shot "ck-1-keyboard"
Click 63 800
Start-Sleep 1
Click 488 800
Start-Sleep 1
Click 1021 732
Start-Sleep 1
Click 595 800
Start-Sleep 1
Shot "ck-2-typed"
Write-Output "done"
