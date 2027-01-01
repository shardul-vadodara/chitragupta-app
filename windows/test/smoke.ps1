# Drives the built app on a real desktop: Ctrl+Alt+N, staying near the clock,
# one window only, and an update put in place. Run on a trial build only.
#   pwsh windows/test/smoke.ps1 build/windows/x64/runner/Release shots
param([string]$Built, [string]$Shots)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class W {
  public struct R { public int L, T, Right, B; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string c, string t);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static int Width(IntPtr h) { R r; GetWindowRect(h, out r); return r.Right - r.L; }
}
'@
$script:bad = 0
function Check([string]$what, [scriptblock]$ok, [int]$seconds = 15) {
  $until = (Get-Date).AddSeconds($seconds)
  while (-not ($yes = & $ok) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 250 }
  Write-Host ($yes ? "ok    $what" : "FAIL  $what")
  if (-not $yes) { $script:bad++ }
}
function Shot([string]$name) {
  Start-Sleep -Milliseconds 800
  $b = [Windows.Forms.SystemInformation]::VirtualScreen
  $i = [Drawing.Bitmap]::new($b.Width, $b.Height)
  [Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
  $i.Save((Join-Path $Shots "$name.png"))
}
function Keys([string]$k) { [Windows.Forms.SendKeys]::SendWait($k); Start-Sleep -Milliseconds 300 }
function Window { [W]::FindWindowW('FLUTTER_RUNNER_WIN32_WINDOW', 'Chitragupta') }

New-Item -ItemType Directory -Force $Shots | Out-Null
$Shots = (Resolve-Path $Shots).Path
$root = Join-Path ([IO.Path]::GetTempPath()) 'chitragupta smoke'
if (Test-Path $root) { Remove-Item -Recurse -Force $root }
$vault = New-Item -ItemType Directory "$root\vault"
Copy-Item -Recurse $Built "$root\app"
$prefs = New-Item -ItemType Directory -Force "$env:APPDATA\Chitragupta\Chitragupta"
@{ 'flutter.vault' = $vault.FullName; 'flutter.check_updates' = $false } | ConvertTo-Json | Set-Content "$prefs\shared_preferences.json"
function Notes([string]$text) { @(Get-ChildItem -Recurse $vault -Filter *.md | Where-Object { (Get-Content -Raw $_) -match $text }).Count }

$app = Start-Process "$root\app\chitragupta.exe" -PassThru
Check 'opens' { (Window) -ne [IntPtr]::Zero -and [W]::IsWindowVisible((Window)) } 40
Start-Sleep 5
Shot '1_open'
$h = Window; $wide = [W]::Width($h)

$pad = Start-Process notepad -PassThru
Start-Sleep 4
$other = [W]::GetForegroundWindow()
Check 'another program is in front' { $other -ne $h }
Keys '^%n'
Check 'Ctrl+Alt+N opens the small window in front' { [W]::GetForegroundWindow() -eq $h -and [W]::Width($h) -lt $wide }
Start-Sleep 1
Shot '2_quick'
Keys 'Thought of it in Notepad'
Keys '{ENTER}'
Check 'Enter saves it' { (Notes 'Thought of it in Notepad') -eq 1 }
Check 'the window is as it was, and the other program in front' { [W]::Width($h) -eq $wide -and [W]::GetForegroundWindow() -eq $other }
Shot '3_back'

[W]::PostMessageW($h, 0x10, 0, 0) | Out-Null
Check 'closing it leaves the app running, out of sight' { -not $app.HasExited -and -not [W]::IsWindowVisible($h) }
Keys '^%n'
Check 'the shortcut still works' { [W]::IsWindowVisible($h) -and [W]::GetForegroundWindow() -eq $h }
Start-Sleep 1
Keys 'Kept{ESC}'
Check 'Esc puts it away' { -not [W]::IsWindowVisible($h) }
Check 'and saves nothing' { (Notes 'Kept') -eq 0 } 1
$second = Start-Process "$root\app\chitragupta.exe" -PassThru
Check 'opening it again shows the one running' { $second.HasExited -and [W]::IsWindowVisible($h) -and [W]::Width($h) -eq $wide }
Shot '4_shown'

Copy-Item -Recurse "$root\app" "$root\new"
Set-Content "$root\new\data\marker.txt" 'new'
Start-Process "$root\new\chitragupta.exe" -ArgumentList '--replace', $app.Id, "`"$root\app`""
Start-Sleep 2
Check 'an update waits for the app to close' { -not (Test-Path "$root\app\data\marker.txt") } 1
Stop-Process -Id $app.Id
Check 'then takes its place' { Test-Path "$root\app\data\marker.txt" } 30
Check 'and opens' { @(Get-Process chitragupta -ErrorAction SilentlyContinue | Where-Object Path -eq "$root\app\chitragupta.exe").Count -eq 1 -and [W]::IsWindowVisible((Window)) } 30
Start-Sleep 5
Shot '5_updated'
Get-Process chitragupta -ErrorAction SilentlyContinue | Stop-Process
$pad, (Get-Process notepad -ErrorAction SilentlyContinue) | Stop-Process -ErrorAction SilentlyContinue
if ($bad) { Write-Host "$bad failed"; exit 1 }
Write-Host 'All passed'
