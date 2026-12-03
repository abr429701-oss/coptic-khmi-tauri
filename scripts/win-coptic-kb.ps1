$ErrorActionPreference = 'Continue'
mkdir out -Force | Out-Null
Invoke-WebRequest -Uri "https://is.gd/khmi_windows" -OutFile win.zip
Expand-Archive win.zip -DestinationPath win -Force
$exe = (Resolve-Path "win\Coptic Khmi-win32-x64\Coptic Khmi.exe").Path
Write-Output "exe: $exe"
Start-Process $exe
Start-Sleep 40
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$cs = @'
using System; using System.Runtime.InteropServices;
public class U32 {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int X, int Y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  public struct RECT { public int Left, Top, Right, Bottom; }
  public struct POINT { public int X, Y; }
}
'@
Add-Type -TypeDefinition $cs -ReferencedAssemblies System.Drawing
$p = Get-Process -Name "Coptic Khmi" -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $p) { Write-Output "WINDOW NOT FOUND"; exit 1 }
$hwnd = $p.MainWindowHandle
[U32]::SetWindowPos($hwnd, [IntPtr]::Zero, 0, 0, 0, 0, 1) | Out-Null
Start-Sleep 2
$wr = New-Object U32+RECT; [U32]::GetWindowRect($hwnd, [ref]$wr) | Out-Null
$cr = New-Object U32+RECT; [U32]::GetClientRect($hwnd, [ref]$cr) | Out-Null
$pt = New-Object U32+POINT; [U32]::ClientToScreen($hwnd, [ref]$pt) | Out-Null
Write-Output ("window rect: {0},{1} - {2},{3}" -f $wr.Left,$wr.Top,$wr.Right,$wr.Bottom)
Write-Output ("client size: {0}x{1} at screen {2},{3}" -f ($cr.Right-$cr.Left),($cr.Bottom-$cr.Top),$pt.X,$pt.Y)
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Add-Type -AssemblyName System.Windows.Forms
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Output ("screen: {0}x{1}" -f $bounds.Width, $bounds.Height)
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("out\$name.png")
  $g.Dispose(); $b.Dispose()
}
function Click($x, $y) {
  Write-Output "click $x,$y"
  [U32]::SetCursorPos($x, $y) | Out-Null
  Start-Sleep -Milliseconds 300
  [U32]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero)
  Start-Sleep -Milliseconds 120
  [U32]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
}
$win = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
function List-Buttons {
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
  $els = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
  Write-Output "UIA buttons found: $($els.Count)"
  foreach ($e in $els) { $n = $e.Current.Name; if ($n) { Write-Output ("  btn: " + $n) } }
}
function Find-Btn($name) {
  $c1 = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
  $c2 = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $name)
  $ac = New-Object System.Windows.Automation.AndCondition($c1, $c2)
  return $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $ac)
}
function Click-El($el) {
  $r = $el.Current.BoundingRectangle
  Click ([int]($r.X + $r.Width/2)) ([int]($r.Y + $r.Height/2))
}
Shot "ck-0-home"
List-Buttons
# toggle: try Arabic then English accessible name
$tgl = Find-Btn "لوحة المفاتيح القبطية"
if (-not $tgl) { $tgl = Find-Btn "Coptic keyboard" }
if ($tgl) { Write-Output "toggle found via UIA"; Click-El $tgl } else { Write-Output "TOGGLE NOT FOUND VIA UIA" }
Start-Sleep 2
Shot "ck-1-keyboard"
foreach ($ch in @("ⲁ","ⲅ","ⲡ","ⲏ")) {
  $k = Find-Btn $ch
  if ($k) { Click-El $k } else { Write-Output "key not found: $ch" }
  Start-Sleep 1
}
Start-Sleep 1
Shot "ck-2-typed"
Write-Output "done"
