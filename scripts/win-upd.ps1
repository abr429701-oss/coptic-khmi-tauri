$ErrorActionPreference = 'Continue'
mkdir out -Force | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type @'
using System; using System.Runtime.InteropServices;
public class W {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(int f, int dx, int dy, int d, int e);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
'@
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
"bounds: $($bounds.Width)x$($bounds.Height)" | Tee-Object out\res.txt
function Shot($name) {
  $b = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("out\$name.png"); $g.Dispose(); $b.Dispose()
}
function Click($x,$y) { [W]::SetCursorPos($x,$y); Start-Sleep -Milliseconds 400; [W]::mouse_event(2,0,0,0,0); Start-Sleep -Milliseconds 80; [W]::mouse_event(4,0,0,0,0) }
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
$BTN = -join ([char[]](0x062A,0x0646,0x0632,0x064A,0x0644,0x20,0x0648,0x062A,0x062B,0x0628,0x064A,0x062A))
$OLD = $env:OLD_VERSION; if (-not $OLD) { $OLD = "1.0.21" }
$B = "https://github.com/abr429701-oss/coptic-khmi-updates/releases/download"
Invoke-WebRequest "$B/v$OLD/Coptic-Khmi-$OLD-win-x64.zip" -OutFile old.zip
Invoke-WebRequest "$B/v1.0.35/Coptic-Khmi-1.0.35-win-x64.zip" -OutFile new.zip
Expand-Archive new.zip -DestinationPath C:\newref -Force
Expand-Archive old.zip -DestinationPath C:\khmi\app -Force
Get-ChildItem C:\khmi\app | Out-String | Tee-Object out\old-ls.txt
$exe = (Get-ChildItem C:\khmi\app -Filter *.exe -Recurse | Select-Object -First 1).FullName
"exe=$exe" | Tee-Object out\exe.txt
$newexe = (Get-ChildItem C:\newref -Filter *.exe -Recurse | Select-Object -First 1).FullName
$newhash = (Get-FileHash $newexe).Hash; $oldhash = (Get-FileHash $exe).Hash
"newhash=$newhash oldhash=$oldhash" | Tee-Object out\hash.txt
(Invoke-WebRequest "https://raw.githubusercontent.com/abr429701-oss/coptic-khmi-updates/main/latest-windows.json" -UseBasicParsing).Content | Out-File out\feed.txt
Start-Process $exe
Start-Sleep 45
$p = Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.ProcessName -like "*optic*" } | Select-Object -First 1
"proc=$($p.ProcessName) h=$($p.MainWindowHandle)" | Tee-Object out\proc.txt
if ($p) { [W]::ShowWindow($p.MainWindowHandle, 3) | Out-Null; [W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null }
Start-Sleep 5
Shot "w-before"
$el = FindEl @($BTN) 10
if ($el) { "found button at $($el.x),$($el.y)" | Tee-Object out\btn.txt; Click $el.x $el.y } else { "button not found via UIA; clicking by geometry" | Tee-Object out\btn.txt; Click 1088 160 }
Start-Sleep 3
Shot "w-clicked"
foreach ($t in 10,20,30,60,90) {
  Start-Sleep $t
  Shot "w-after-$t"
  (Get-Process | Where-Object { $_.ProcessName -like "*optic*" } | ForEach-Object { "$($_.ProcessName) $($_.Id)" }) -join "; " | Add-Content out\ps.txt
}
Get-ChildItem C:\khmi, C:\khmi\app -Force -ErrorAction SilentlyContinue | Out-String | Tee-Object out\final-ls.txt
$cur = (Get-ChildItem C:\khmi\app -Filter *.exe -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1)
if ($cur) { "installed exe hash=$((Get-FileHash $cur.FullName).Hash) name=$($cur.Name)" | Tee-Object out\final-hash.txt }
Get-ChildItem C:\khmi -Recurse -Depth 2 -Force -ErrorAction SilentlyContinue | Select-Object -First 40 FullName | Out-String | Add-Content out\final-ls.txt
