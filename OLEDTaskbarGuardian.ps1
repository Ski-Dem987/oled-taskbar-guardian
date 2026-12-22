#Requires -Version 7.7
<#
  OLED Taskbar Guardian - bridge-drift build v0.3.0 (Dec 22 2026)
  v0.3.0: Clear idle mode added. Blackout stays the default. Clear parks the
  bridge content out of the bar at idle so a clear taskbar over an animated
  wallpaper shows through with no black band. First-park verify guard for
  top and side taskbars: if the first Clear park cannot be verified hidden,
  that tray falls back to Blackout for the rest of the run and logs it.
  v0.2.0: final consolidation. Maximized windows drift, fullscreen geometry gate,
  layered click-through blackout, cursor baseline decoupled, dead code removed.
  v0.1.10: fullscreen requires foreground rect covering full monitor; maximized windows drift.
  v0.1.9: one bad loop iteration is logged with its line number and survives (20 in a row = exit + restore).
  v0.1.8: fix prevEff local variable overwriting script hashtable in main loop scope.
  v0.1.7: final audit fixes: explicit blackout placement, hover-safe bridge-missing path,
  resume/unlock events reset activity, log rotation, shared shell class list.
  v0.1.6: PP v0.1.5 fixes: hide blackout when bridge missing, unregister loop.
  v0.1.5: Qwen Response 1 + PP v0.1.4 fixes: IsWindowVisible, shell parity,
  event filter, BEAT log, DISAGREE margin, alive-before-bridge, key privacy.
  v0.1.4: PP/Qwen audit fixes on v0.1.3 sleep/resume idle fix.
  v0.1.3: sleep/resume idle fix. GetLastInputInfo can report stale idle after
  sleep in the long-running hidden process (reproduced Dec 19 and Dec 20:
  blackout toggling during active use). Blackout now also requires Guardian's
  own activity timer (cursor move, foreground change, key down) to exceed the
  threshold, and a loop gap over 15s (sleep/resume) resets that timer.

  PROVEN MECHANISM (Windows 11 26H2, build 26300): the live taskbar renderer is the
  direct child window "Windows.UI.Composition.DesktopWindowContentBridge" of
  Shell_TrayWnd. Moving THAT child shifts the entire visible taskbar (weather, Start,
  icons, tray, clock) as one piece, and it stays put. Verified visually + geometrically.

  DEAD MECHANISM: moving the top-level Shell_TrayWnd window does NOT work on this
  build - Explorer actively defends its rect (move, resize, lift all revert instantly).
  The old Guardian / AlomWare parent-move approach is dead here. We never touch the
  parent, never resize anything, never change the work area.

  SIDE EFFECTS AT EXTREMES: the bridge is full-width, so drifting it +half opens a gap
  on the left and clips the right (into the clock/date); -half clips the left (weather)
  and gaps the right. A centered range +/- (TravelPixels/2) halves the worst of both vs
  a one-sided drift. On a black wallpaper the gap is invisible.

  VERTICAL LIFT: content is lifted 0..VerticalPixels px (negative relative y). Only the
  top padding rows of the bridge are clipped by the parent; icon glyphs sit lower and
  are not clipped at typical scaling. -Test holds the lift extreme so you can confirm.

  HONEST WEAR MATH: travel 96 default (+/-48) rests nearly every column of a
  ~32px icon for a large share of each cycle. Drift spreads wear; it does not
  make pixels immortal. NO SOFTWARE CAN PROMISE NO BURN-IN EVER. This removes the
  static-image mechanism and rests pixels when idle; the panel's own CPC + pixel
  refresh and the warranty are the backstop.

  Pairs with TranslucentTB (clear), dark mode, moderate brightness, 5-min screen-off,
  standby pixel refresh. Auto-hide OFF. Do NOT run RoundedTB / other taskbar resizers.
  Primary monitor only by default; -AllMonitors opt-in.

  Test:    pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -Test
  Run:     pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1
  Recover: ... -Restore     Start with Windows: ... -Install     Remove: ... -Uninstall
  Desktop icon (no PowerShell window): ... -CreateDesktopShortcut
  Options: -TravelPixels 96  -VerticalPixels 2 (0=off)  -ShiftEverySeconds 75
           -IdleBlackoutSeconds 300 (0=off)  -IdleMode Blackout|Clear  -AllMonitors

  IDLE MODES: Blackout (default) covers the bar with a solid black strip.
  Clear is for TranslucentTB clear over an animated wallpaper: instead of
  covering the bar, the bridge content is moved one full bar-height down,
  out of the parent clip, so the clear parent and moving wallpaper show
  through with no icons, clock, or black band. Hover restores the content
  centered. Clear relies on the wallpaper actually moving; if the wallpaper
  has static bright elements in the bar rows, Blackout is the safer mode.
  Clear parks one bar-height down. Bottom taskbars are the proven case.
  On a top or side taskbar the first park is verified before it is trusted:
  the bridge must read back at the parked position and clear of the tray
  rect, or that tray falls back to Blackout for the rest of the run.
#>
param(
  [int]$ShiftEverySeconds = 75,
  [int]$TravelPixels = 96,
  [int]$VerticalPixels = 2,
  [int]$IdleBlackoutSeconds = 300,
  [ValidateSet('Blackout','Clear')]
  [string]$IdleMode = 'Blackout',
  [switch]$AllMonitors,
  [switch]$Install,
  [switch]$Uninstall,
  [switch]$CreateDesktopShortcut,
  [switch]$Restore,
  [switch]$Test
)
$ErrorActionPreference = 'Stop'
$RunName = 'OLEDTaskbarGuardian'
$runKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$LogPath = Join-Path (Split-Path -Parent $PSCommandPath) 'OLEDTaskbarGuardian.log'
$BRIDGE_CLASS = 'Windows.UI.Composition.DesktopWindowContentBridge'

function Write-Log([string]$msg) {
  $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
  Write-Host $line
  try {
    $script:logWrites++
    if (($script:logWrites % 200) -eq 1 -and (Test-Path -LiteralPath $LogPath) -and ((Get-Item -LiteralPath $LogPath).Length -gt 1048576)) {
      Move-Item -LiteralPath $LogPath -Destination ($LogPath + '.old') -Force
    }
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
  } catch {}
}
function Wait-Pump([int]$ms) {
  $n = [Math]::Max(1, [int]($ms / 100))
  for ($i = 0; $i -lt $n; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
}
function Fmt($r) { if ($null -eq $r) { 'null' } else { '({0},{1},{2}x{3})' -f $r.L, $r.T, $r.W, $r.H } }

# Windows Terminal can ignore -WindowStyle Hidden and leave a visible PowerShell
# window open, so launch through a tiny VBS file that starts pwsh with window
# style 0 (hidden). PowerShell still runs in the background, Guardian lives in
# the tray, and Exit from the tray menu stops it cleanly.
function New-HiddenLauncher {
  $pwshPath = (Get-Process -Id $PID).Path
  if (-not $pwshPath) { $pwshPath = (Get-Command pwsh.exe -ErrorAction Stop).Source }
  $scriptDir = Split-Path -Parent $PSCommandPath
  $launcherPath = Join-Path $scriptDir 'Launch-OLEDTaskbarGuardian.vbs'
  $guardianArgs = "-ShiftEverySeconds $ShiftEverySeconds -TravelPixels $TravelPixels -VerticalPixels $VerticalPixels -IdleBlackoutSeconds $IdleBlackoutSeconds -IdleMode $IdleMode"
  if ($AllMonitors) { $guardianArgs += ' -AllMonitors' }
  $vbs = @"
Set shell = CreateObject("WScript.Shell")
shell.Run """$pwshPath"" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$PSCommandPath"" $guardianArgs", 0, False
"@
  $vbsEnc = if ($vbs -match '[^\x00-\x7F]') { 'Unicode' } else { 'ASCII' }
  Set-Content -LiteralPath $launcherPath -Value $vbs -Encoding $vbsEnc
  return $launcherPath
}

if ($CreateDesktopShortcut) {
  $launcherPath = New-HiddenLauncher
  $pwshPath = (Get-Process -Id $PID).Path
  if (-not $pwshPath) { $pwshPath = (Get-Command pwsh.exe -ErrorAction Stop).Source }
  $shortcutPath = Join-Path ([Environment]::GetFolderPath('Desktop')) 'OLED Taskbar Guardian.lnk'
  $wsh = New-Object -ComObject WScript.Shell
  $shortcut = $wsh.CreateShortcut($shortcutPath)
  $shortcut.TargetPath = "$env:WINDIR\System32\wscript.exe"
  $shortcut.Arguments = "`"$launcherPath`""
  $shortcut.WorkingDirectory = Split-Path -Parent $PSCommandPath
  $shortcut.IconLocation = "$pwshPath,0"
  $shortcut.Description = 'Launch OLED Taskbar Guardian hidden'
  $shortcut.Save()
  Write-Host "Desktop launcher created: $shortcutPath"
  Write-Host "Hidden launcher file: $launcherPath"
  Write-Host 'Double-click the desktop icon to run Guardian with no PowerShell window. PowerShell still runs hidden in the background. Stop Guardian from its tray icon.'
  exit 0
}
if ($Uninstall) {
  Remove-ItemProperty -Path $runKey -Name $RunName -ErrorAction SilentlyContinue
  Write-Host 'Startup entry removed.'; exit 0
}
if ($Install) {
  $launcherPath = New-HiddenLauncher
  $cmd = "`"$env:WINDIR\System32\wscript.exe`" `"$launcherPath`""
  Set-ItemProperty -Path $runKey -Name $RunName -Value $cmd
  Write-Host 'Will start with Windows, hidden, no PowerShell window.'; exit 0
}

Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class TBG {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
  [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string title);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr childAfter, string cls, string title);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, StringBuilder s, int max);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll", SetLastError=true)] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
  [DllImport("user32.dll")] public static extern bool GetMonitorInfoW(IntPtr mon, ref MONITORINFO mi);
  [DllImport("user32.dll", SetLastError=true)] public static extern bool GetLastInputInfo(ref LASTINPUTINFO lii);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetLayeredWindowAttributes(IntPtr h, uint crKey, byte bAlpha, uint dwFlags);
  public static int FirstKeyDown() { for (int vk = 0x01; vk <= 0xFE; vk++) if ((GetAsyncKeyState(vk) & 0x8000) != 0) return vk; return 0; }
  [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll", EntryPoint="GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr h, int idx);
  [DllImport("user32.dll", EntryPoint="SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr h, int idx, IntPtr v);
  [DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int state);
}
'@
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing.Common

# Blackout window: plain Form, no compiled subclass (PowerShell 7 cannot compile
# a Form subclass without extra assembly references). Click-through, no-activate
# and tool-window styles are applied via Win32 extended style after handle creation.
# Deliberately NOT layered: a layered window with no alpha/colour-key can render invisible.
function New-BlackoutForm {
  $f = New-Object System.Windows.Forms.Form
  $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
  $f.ShowInTaskbar = $false
  $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
  $f.BackColor = [System.Drawing.Color]::Black
  $f.TopMost = $true
  $ex = [TBG]::GetWindowLongPtr($f.Handle, -20)
  $newEx = [IntPtr]($ex.ToInt64() -bor 0x00000020 -bor 0x08000000 -bor 0x00000080 -bor 0x00080000)
  [void][TBG]::SetWindowLongPtr($f.Handle, -20, $newEx)
  [void][TBG]::SetLayeredWindowAttributes($f.Handle, 0, 255, 0x2)
  [void][TBG]::SetWindowPos($f.Handle, [IntPtr]::Zero, 0, 0, 0, 0, (0x1 -bor 0x2 -bor 0x4 -bor 0x10 -bor 0x20))
  return $f
}

# Per-monitor-v2 DPI awareness so coordinates are real physical pixels (Win10 1703+).
try {
  if (-not [TBG]::SetProcessDpiAwarenessContext([IntPtr](-4))) { [void][TBG]::SetProcessDPIAware() }
} catch { try { [void][TBG]::SetProcessDPIAware() } catch {} }

$SWP_DRIFT = 0x1 -bor 0x4 -bor 0x10 -bor 0x200   # NOSIZE|NOZORDER|NOACTIVATE|NOOWNERZORDER (synchronous)
$script:ShellClasses = @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd', 'XamlExplorerHostIslandWindow', 'XamlExplorerHostIslandWindow_WASDK')
$script:enumList = $null
$script:forms = @{}
$script:paused = $false
$script:exit = $false
$script:forceShift = $false
$script:failCount = 0
$script:resets = 0
$script:parkResets = 0
$script:coveredState = @{}
$script:clearIdleState = @{}
$script:clearVerified = @{}
$script:clearFallback = @{}

$enumCb = [TBG+EnumProc]{
  param($hw, $lp)
  $sb = New-Object System.Text.StringBuilder 64
  [void][TBG]::GetClassNameW($hw, $sb, 64)
  if ($sb.ToString() -eq 'Shell_SecondaryTrayWnd') { $script:enumList.Add($hw) }
  return $true
}

function Get-TrayWindows {
  $list = New-Object 'System.Collections.Generic.List[System.IntPtr]'
  $h = [TBG]::FindWindowW('Shell_TrayWnd', $null)
  if ($h -ne [IntPtr]::Zero) { $list.Add($h) }
  if ($AllMonitors) {
    $script:enumList = $list
    [void][TBG]::EnumWindows($enumCb, [IntPtr]::Zero)
  }
  return ,$list
}

function Get-Rect([IntPtr]$h) {
  $r = New-Object 'TBG+RECT'
  if (-not [TBG]::GetWindowRect($h, [ref]$r)) { return $null }
  return @{ L = $r.L; T = $r.T; W = ($r.R - $r.L); H = ($r.B - $r.T) }
}

# Relative to the IMMEDIATE parent's client origin (the coordinate rule learned the hard way).
function Get-RelRect([IntPtr]$h) {
  $par = [TBG]::GetParent($h)
  if ($par -eq [IntPtr]::Zero) { return $null }
  $p = New-Object 'TBG+POINT'; $p.X = 0; $p.Y = 0
  [void][TBG]::ClientToScreen($par, [ref]$p)
  $r = New-Object 'TBG+RECT'
  if (-not [TBG]::GetWindowRect($h, [ref]$r)) { return $null }
  return @{ L = ($r.L - $p.X); T = ($r.T - $p.Y); W = ($r.R - $r.L); H = ($r.B - $r.T) }
}

# The live renderer: direct child bridge whose size equals the full bar. Excludes the
# phantom CoreWindow (different class) and any smaller helper bridges.
$script:bridgeCandidates = $null
$bridgeCb = [TBG+EnumProc]{
  param($h, $l)
  $sb = New-Object System.Text.StringBuilder 128
  [void][TBG]::GetClassNameW($h, $sb, 128)
  if ($sb.ToString() -eq $BRIDGE_CLASS) { $script:bridgeCandidates.Add($h) }
  return $true
}
function Get-BridgeForTray([IntPtr]$tray) {
  # FindWindowEx cannot see the XAML bridge on this build (proven Dec 18);
  # EnumChildWindows can, and is what the working probe used.
  $tr = Get-Rect $tray
  if ($null -eq $tr) { return [IntPtr]::Zero }
  $script:bridgeCandidates = New-Object 'System.Collections.Generic.List[System.IntPtr]'
  [void][TBG]::EnumChildWindows($tray, $bridgeCb, [IntPtr]::Zero)
  foreach ($h in $script:bridgeCandidates) {
    if ([TBG]::GetParent($h) -ne $tray) { continue }
    $r = Get-Rect $h
    if ($null -ne $r -and $r.W -eq $tr.W -and $r.H -eq $tr.H) { return $h }
  }
  # No exact-size bridge this tick (scale/resolution transition): skip rather
  # than drift a partial helper bridge.
  return [IntPtr]::Zero
}

function Set-Bridge([IntPtr]$bridge, [int]$x, [int]$y, [int]$w, [int]$h, [switch]$Verify) {
  $ok = [TBG]::SetWindowPos($bridge, [IntPtr]::Zero, $x, $y, 0, 0, $SWP_DRIFT)
  if (-not $ok) {
    $err = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $script:failCount++
    if ($Verify -or $script:failCount -le 5 -or ($script:failCount % 100) -eq 0) { Write-Log ("FAIL SetWindowPos bridge={0} target=({1},{2}) win32err={3} fail#{4}" -f $bridge, $x, $y, $err, $script:failCount) }
    return $false
  }
  if ($Verify) {
    Start-Sleep -Milliseconds 200
    $rr = Get-RelRect $bridge
    $match = ($null -ne $rr) -and $rr.L -eq $x -and $rr.T -eq $y -and $rr.W -eq $w -and $rr.H -eq $h
    if (-not $match) {
      $script:failCount++
      Write-Log ("FAIL verify bridge={0} wanted=({1},{2},{3}x{4}) actual={5} - Explorer may have snapped it back" -f $bridge, $x, $y, $w, $h, (Fmt $rr))
      return $false
    }
  }
  return $true
}

function Restore-All {
  foreach ($tray in (Get-TrayWindows)) {
    try {
      $bridge = Get-BridgeForTray $tray
      if ($bridge -eq [IntPtr]::Zero) { Write-Log ("Restore-All: no exact-size bridge for tray {0}; skipped." -f $tray); continue }
      $tr = Get-Rect $tray
      if ($tr) {
        if (Set-Bridge $bridge 0 0 $tr.W $tr.H -Verify) {
          $script:clearIdleState.Remove($tray.ToString())
        }
      }
    } catch { Write-Log ("Restore-All tray {0} failed: {1}" -f $tray, $_.Exception.Message) }
  }
  foreach ($k in @($script:forms.Keys)) { try { if ([TBG]::IsWindowVisible($script:forms[$k].Handle)) { [void][TBG]::ShowWindow($script:forms[$k].Handle, 0) } } catch {} }
}

function Get-IdleDetail {
  $lii = New-Object 'TBG+LASTINPUTINFO'
  $lii.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'TBG+LASTINPUTINFO')
  if (-not [TBG]::GetLastInputInfo([ref]$lii)) { return @{ Idle = 0; DwTime = 0; Tick = 0; Ok = $false; Err = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error() } }
  # Fail safe: dwTime 0 means no valid last-input stamp. Never blackout on it.
  if ($lii.dwTime -eq 0) { return @{ Idle = 0; DwTime = 0; Tick = 0; Ok = $false; Err = 0 } }
  $tick = [int64][Environment]::TickCount
  if ($tick -lt 0) { $tick += 4294967296 }
  $diff = $tick - [int64]$lii.dwTime
  if ($diff -lt 0) { $diff += 4294967296 }
  return @{ Idle = [int][Math]::Floor($diff / 1000); DwTime = [int64]$lii.dwTime; Tick = $tick; Ok = $true; Err = 0 }
}
function Test-Fullscreen {
  # QUNS can keep reporting fullscreen after a game closes while focus is
  # back on the desktop or taskbar. Shell focus is never a fullscreen app,
  # so it must override QUNS or drift stays held on the desktop view.
  $fg = [TBG]::GetForegroundWindow()
  if ($fg -ne [IntPtr]::Zero) {
    $fgClass = Get-WindowClass $fg
    if ($fgClass -in $script:ShellClasses) { return $false }
  }
  $s = 0
  [void][TBG]::SHQueryUserNotificationState([ref]$s)
  if (-not ($s -eq 2 -or $s -eq 3 -or $s -eq 4)) { return $false }  # busy / D3D fullscreen / presentation
  # QUNS busy also fires for maximized windows where taskbar stays visible.
  # Only count fullscreen when foreground rect covers the full monitor,
  # including taskbar area. Maximized rect ends at work-area bottom.
  if ($fg -eq [IntPtr]::Zero) { return $true }
  $fr = Get-Rect $fg
  if ($null -eq $fr) { return $true }
  $m = New-Object 'TBG+MONITORINFO'; $m.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'TBG+MONITORINFO')
  [void][TBG]::GetMonitorInfoW([TBG]::MonitorFromWindow($fg, 2), [ref]$m)
  return ($fr.L -le $m.rcMonitor.L -and $fr.T -le $m.rcMonitor.T -and ($fr.L + $fr.W) -ge $m.rcMonitor.R -and ($fr.T + $fr.H) -ge $m.rcMonitor.B)
}

function Get-WindowClass([IntPtr]$h) {
  $sb = New-Object System.Text.StringBuilder 128
  [void][TBG]::GetClassNameW($h, $sb, 128)
  return $sb.ToString()
}

# Names the foreground window for the covered-pause log line, so a false
# pause identifies its culprit instead of staying a guess.
function Get-ForegroundInfo {
  $fg = [TBG]::GetForegroundWindow()
  if ($fg -eq [IntPtr]::Zero) { return 'class=(none) process=(none)' }
  $procName = '(unknown)'
  try {
    $pidValue = [uint32]0
    [void][TBG]::GetWindowThreadProcessId($fg, [ref]$pidValue)
    if ($pidValue -gt 0) { $procName = (Get-Process -Id $pidValue -ErrorAction Stop).ProcessName }
  } catch {}
  return ('class={0} process={1}' -f (Get-WindowClass $fg), $procName)
}

function Test-ForegroundCovers([IntPtr]$tray) {
  # Catches borderless fullscreen games/video that QUNS may miss.
  $fg = [TBG]::GetForegroundWindow()
  if ($fg -eq [IntPtr]::Zero) { return $false }
  # The desktop itself (Progman / WorkerW) covers the whole monitor by
  # definition. Counting it as fullscreen paused the drift whenever the
  # desktop had focus, for example right after closing a game, and the
  # bridge then stayed centered while TranslucentTB was clear. Shell
  # windows are never a fullscreen app, so they never count as covering.
  $fgClass = Get-WindowClass $fg
  if ($fgClass -in $script:ShellClasses) { return $false }
  $fr = Get-Rect $fg
  $m = New-Object 'TBG+MONITORINFO'; $m.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'TBG+MONITORINFO')
  [void][TBG]::GetMonitorInfoW([TBG]::MonitorFromWindow($tray, 2), [ref]$m)
  if ($null -eq $fr) { return $false }
  return ($fr.L -le $m.rcMonitor.L -and $fr.T -le $m.rcMonitor.T -and ($fr.L + $fr.W) -ge $m.rcMonitor.R -and ($fr.T + $fr.H) -ge $m.rcMonitor.B)
}

function Test-CursorNear([IntPtr]$tray) {
  $p = New-Object 'TBG+POINT'
  if (-not [TBG]::GetCursorPos([ref]$p)) { return $false }
  $r = Get-Rect $tray
  if ($null -eq $r) { return $false }
  return ($p.X -ge ($r.L - 48) -and $p.X -le ($r.L + $r.W + 48) -and $p.Y -ge ($r.T - 48) -and $p.Y -le ($r.T + $r.H + 48))
}

# Bottom edge test for the Clear first-park guard. A wide tray whose bottom
# sits at the monitor bottom is the proven park case. Anything else, top,
# side, or unknown geometry, must verify its first park before Clear is
# trusted on that tray. Monitor lookup failure returns false, so the guard
# runs rather than being skipped.
function Test-TrayIsBottom([IntPtr]$tray, $tr) {
  if ($null -eq $tr -or $tr.W -le $tr.H) { return $false }
  $m = New-Object 'TBG+MONITORINFO'; $m.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'TBG+MONITORINFO')
  if (-not [TBG]::GetMonitorInfoW([TBG]::MonitorFromWindow($tray, 2), [ref]$m)) { return $false }
  return (($tr.T + $tr.H) -ge ($m.rcMonitor.B - 2))
}

$half = [Math]::Max(0, [int]($TravelPixels / 2))

# ---- one-shot recovery (after a killed process) ---------------------------
if ($Restore) {
  $n = 0
  foreach ($tray in (Get-TrayWindows)) {
    $bridge = Get-BridgeForTray $tray
    if ($bridge -eq [IntPtr]::Zero) { continue }
    $tr = Get-Rect $tray
    if ($tr) { [void](Set-Bridge $bridge 0 0 $tr.W $tr.H -Verify); $n++ }
  }
  Write-Log ("Restore pass done on {0} bridge(s). Failures: {1}. Log: {2}" -f $n, $script:failCount, $LogPath)
  exit 0
}

# ---- smoke test -----------------------------------------------------------
if ($Test) {
  $trays = Get-TrayWindows
  Write-Log ("TEST: {0} taskbar(s). Travel={1} (range +/-{2}) Vertical={3} AllMonitors={4}" -f $trays.Count, $TravelPixels, $half, $VerticalPixels, $AllMonitors.IsPresent)
  foreach ($tray in $trays) {
    $bridge = Get-BridgeForTray $tray
    if ($bridge -eq [IntPtr]::Zero) { Write-Log ("  tray={0}: no bridge child found - skipped" -f $tray); continue }
    $tr = Get-Rect $tray
    $br = Get-RelRect $bridge
    Write-Log ("  tray={0} screen={1}  bridge={2} relative={3}" -f $tray, (Fmt $tr), $bridge, (Fmt $br))

    $okA = Set-Bridge $bridge $half 0 $tr.W $tr.H -Verify
    Write-Log ("  phase +{0}: {1}  WATCH: left gap + right clip (clock/date)" -f $half, $(if ($okA) { 'OK' } else { 'FAILED' }))
    Wait-Pump 2500

    $okB = Set-Bridge $bridge (-$half) 0 $tr.W $tr.H -Verify
    Write-Log ("  phase -{0}: {1}  WATCH: left clip (weather) + right gap" -f $half, $(if ($okB) { 'OK' } else { 'FAILED' }))
    Wait-Pump 2500

    if ($VerticalPixels -gt 0) {
      $okL = Set-Bridge $bridge 0 (-$VerticalPixels) $tr.W $tr.H -Verify
      Write-Log ("  lift -{0}px: {1}  WATCH: content up; icon tops should NOT clip" -f $VerticalPixels, $(if ($okL) { 'OK' } else { 'FAILED' }))
      Wait-Pump 2000
    } else { Write-Log '  lift disabled (VerticalPixels=0).' }

    [void](Set-Bridge $bridge 0 0 $tr.W $tr.H -Verify)

    $f = New-BlackoutForm
    [void][TBG]::SetWindowPos($f.Handle, [IntPtr](-1), $tr.L, $tr.T, $tr.W, $tr.H, 0x10)
    [void][TBG]::ShowWindow($f.Handle, 4)
    [void][TBG]::SetWindowPos($f.Handle, [IntPtr](-1), $tr.L, $tr.T, $tr.W, $tr.H, 0x10)
    Write-Log '  blackout strip shown for 2s - you should see a solid black band over the taskbar.'
    Wait-Pump 2000
    [void][TBG]::ShowWindow($f.Handle, 0); $f.Dispose()

    if ($IdleMode -eq 'Clear') {
      if (-not (Test-TrayIsBottom $tray $tr)) { Write-Log '  clear idle note: top or side taskbar. The live first-park guard will verify this park or fall back to Blackout.' }
      try {
        $okC = Set-Bridge $bridge 0 $tr.H $tr.W $tr.H -Verify
        Write-Log ("  clear idle phase: {0}  WATCH: icons/clock gone, TranslucentTB clear wallpaper showing, no black band" -f $(if ($okC) { 'OK' } else { 'FAILED' }))
        Wait-Pump 3000
      } finally {
        $okCR = Set-Bridge $bridge 0 0 $tr.W $tr.H -Verify
        Write-Log ("  clear idle restore: {0}" -f $(if ($okCR) { 'content back at (0,0).' } else { 'FAILED - run -Restore or restart Explorer' }))
      }
      Wait-Pump 1000
    }

    $okR = Set-Bridge $bridge 0 0 $tr.W $tr.H -Verify
    Write-Log ("  restore to (0,0): {0}" -f $(if ($okR) { 'OK, stock content back' } else { 'FAILED - run -Restore or restart Explorer' }))
  }
  Write-Log ("TEST done. Failures: {0}. Log: {1}" -f $script:failCount, $LogPath)
  exit 0
}

# ---- single instance (survives an abandoned mutex from a killed process) --
$mutex = New-Object System.Threading.Mutex($false, 'Local\OLEDTaskbarGuardian')
$haveMutex = $false
try { $haveMutex = $mutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $haveMutex = $true }
if (-not $haveMutex) { Write-Host 'OLED Taskbar Guardian is already running.'; exit 0 }

# ---- tray icon ------------------------------------------------------------
$ni = New-Object System.Windows.Forms.NotifyIcon
$ni.Icon = [System.Drawing.SystemIcons]::Shield
$ni.Text = 'OLED Taskbar Guardian (bridge drift)'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miPause = $menu.Items.Add('Pause')
$miShift = $menu.Items.Add('Shift now')
$miExit  = $menu.Items.Add('Exit (restore taskbar)')
$ni.ContextMenuStrip = $menu
$miPause.add_Click({
  $script:paused = -not $script:paused
  if ($script:paused) { $miPause.Text = 'Resume'; Restore-All } else { $miPause.Text = 'Pause' }
})
$miShift.add_Click({ $script:forceShift = $true })
$miExit.add_Click({ $script:exit = $true })
$ni.add_DoubleClick({ $script:forceShift = $true })
$ni.Visible = $true
$runVal = try { (Get-ItemProperty -Path $runKey -Name $RunName -ErrorAction Stop).$RunName } catch { '(none)' }
Write-Log ("ARGS v0.3.0 ShiftEvery={0} Travel={1} Vertical={2} Idle={3} IdleMode={4} AllMon={5} Session={6} PID={7} Script={8} Run=[{9}]" -f $ShiftEverySeconds, $TravelPixels, $VerticalPixels, $IdleBlackoutSeconds, $IdleMode, $AllMonitors.IsPresent, [System.Diagnostics.Process]::GetCurrentProcess().SessionId, $PID, $PSCommandPath, $runVal)
Write-Log ("CMDLINE {0}" -f [Environment]::CommandLine)
Write-Log ("Started bridge drift. Travel={0} (+/-{1}) Vertical={2} ShiftEvery={3}s IdleBlackout={4}s IdleMode={5} AllMonitors={6}" -f $TravelPixels, $half, $VerticalPixels, $ShiftEverySeconds, $IdleBlackoutSeconds, $IdleMode, $AllMonitors.IsPresent)

# ---- main loop ------------------------------------------------------------
$range = if ($half -ge 1) { (-$half)..$half } else { @(0) }
$seq = @($range | Sort-Object { Get-Random })
$seqIdx = 0
$phase = 0
$lift = 0
$lastShift = [DateTime]::UtcNow
$script:lastActivityUtc = [DateTime]::UtcNow
$script:lastLoopUtc = [DateTime]::UtcNow
$script:lastCursorX = $null
$script:lastCursorY = $null
$script:lastForeground = [IntPtr]::Zero
$script:prevEff = @{}
$script:lastDw = 0
$script:lastReason = 'start'
$script:lastDisagree = [DateTime]::MinValue
$script:lastBeat = [DateTime]::UtcNow
$script:lastNoBridge = [DateTime]::MinValue
$script:lastIdleOk = $true
if ($IdleBlackoutSeconds -gt 0 -and $IdleBlackoutSeconds -lt 60) {
  Write-Log ("WARNING IdleBlackoutSeconds={0} is below 60. Short thresholds trigger the idle mode during normal reading pauses." -f $IdleBlackoutSeconds)
}

try { Register-ObjectEvent -InputObject ([Microsoft.Win32.SystemEvents]) -EventName PowerModeChanged -SourceIdentifier GuardianPM | Out-Null } catch { Write-Log ("PowerModeChanged register failed: {0}" -f $_.Exception.Message) }
try { Register-ObjectEvent -InputObject ([Microsoft.Win32.SystemEvents]) -EventName SessionSwitch -SourceIdentifier GuardianSS | Out-Null } catch { Write-Log ("SessionSwitch register failed: {0}" -f $_.Exception.Message) }
try {
  while (-not $script:exit) {
    try {
    [System.Windows.Forms.Application]::DoEvents()
    $now = [DateTime]::UtcNow
    $fs = Test-Fullscreen
    $idleDetail = Get-IdleDetail
    $idle = $idleDetail.Idle
    # Sleep/resume: loop normally ticks every ~250ms. A long gap means the
    # machine slept or the process was frozen. Reset own activity timer so
    # stale idle data cannot blackout the bar right after wake.
    $loopGap = ($now - $script:lastLoopUtc).TotalSeconds
    if ($loopGap -lt 0) { $loopGap = 999 }
    $reason = $null
    if ($loopGap -gt 15) {
      $reason = 'resume'
      Write-Log ("Resume detected: loop gap {0:N0}s, reported idle {1}s. Activity timer reset, idle mode suppressed until {2}s of real inactivity." -f $loopGap, $idle, $IdleBlackoutSeconds)
    }
    $script:lastLoopUtc = $now
    foreach ($e in @(Get-Event -SourceIdentifier 'Guardian*' -ErrorAction SilentlyContinue)) {
      try {
        $evMode = [string]$e.SourceEventArgs.Mode; $evReason = [string]$e.SourceEventArgs.Reason
        Write-Log ("EVENT {0} mode={1} reason={2}" -f $e.SourceIdentifier, $evMode, $evReason)
        if ($evMode -eq 'Resume' -or $evReason -in @('SessionUnlock', 'SessionLogon', 'ConsoleConnect', 'RemoteConnect')) { $reason = 'event' }
      } catch {}
      Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
    }
    if ($idleDetail.Ok -ne $script:lastIdleOk) {
      $script:lastIdleOk = $idleDetail.Ok
      Write-Log ("Idle API ok={0} err={1} dwTime={2}" -f $idleDetail.Ok, $idleDetail.Err, $idleDetail.DwTime)
    }
    # Own activity signals, independent of GetLastInputInfo.
    $cursorPt = New-Object 'TBG+POINT'
    if ([TBG]::GetCursorPos([ref]$cursorPt)) {
      $cursorMoved = ($null -ne $script:lastCursorX -and ([Math]::Abs($cursorPt.X - $script:lastCursorX) + [Math]::Abs($cursorPt.Y - $script:lastCursorY)) -ge 3)
      if ($cursorMoved) { $reason = 'cursor'; $script:lastCursorX = $cursorPt.X; $script:lastCursorY = $cursorPt.Y }
      elseif ($null -eq $script:lastCursorX) { $script:lastCursorX = $cursorPt.X; $script:lastCursorY = $cursorPt.Y }
    }
    $fgNow = [TBG]::GetForegroundWindow()
    $ownFg = $false
    foreach ($ff in $script:forms.Values) { try { if ($ff.IsHandleCreated -and $ff.Handle -eq $fgNow) { $ownFg = $true } } catch {} }
    if (-not $ownFg) {
      if ($fgNow -ne $script:lastForeground) { $reason = 'foreground' }
      $script:lastForeground = $fgNow
    }
    $vk = [TBG]::FirstKeyDown()
    if ($vk -ne 0) { $reason = 'key' }
    if ($idleDetail.Ok -and $idleDetail.DwTime -ne $script:lastDw) { $reason = 'dwTime' }
    if ($idleDetail.Ok) { $script:lastDw = $idleDetail.DwTime }
    if ($reason) { $script:lastActivityUtc = $now; $script:lastReason = $reason }
    if ($idleDetail.Ok -and $idle -le 2) {
      $cand = $now.AddSeconds(-$idle)
      if ($cand -gt $script:lastActivityUtc) { $script:lastActivityUtc = $cand; if (-not $reason) { $script:lastReason = 'reportedIdle' } }
    }
    $ownIdle = [Math]::Max(0, [int][Math]::Floor(($now - $script:lastActivityUtc).TotalSeconds))
    $idleBase = ($IdleBlackoutSeconds -gt 0) -and ($idle -ge $IdleBlackoutSeconds) -and ($ownIdle -ge $IdleBlackoutSeconds) -and (-not $fs) -and (-not $script:paused)
    if ($IdleBlackoutSeconds -gt 0 -and $idle -ge ($IdleBlackoutSeconds + 3) -and $ownIdle -lt $IdleBlackoutSeconds -and ($now - $script:lastDisagree).TotalSeconds -ge 10) {
      $script:lastDisagree = $now
      Write-Log ("DISAGREE reportedIdle={0}s ownIdle={1}s lastReason={2} dwTime={3} tick={4} tick64={5} ok={6} fg=[{7}]" -f $idle, $ownIdle, $script:lastReason, $idleDetail.DwTime, $idleDetail.Tick, [Environment]::TickCount64, $idleDetail.Ok, (Get-ForegroundInfo))
    }
    if (($now - $script:lastBeat).TotalSeconds -ge 60) {
      $script:lastBeat = $now
      Write-Log ("BEAT reportedIdle={0}s ownIdle={1}s dwTime={2} tick={3} tick64={4} ok={5} fs={6} lastReason={7}" -f $idle, $ownIdle, $idleDetail.DwTime, $idleDetail.Tick, [Environment]::TickCount64, $idleDetail.Ok, $fs, $script:lastReason)
    }
    $alive = @{}
    foreach ($tray in (Get-TrayWindows)) {
      $key = $tray.ToString()
      $alive[$key] = $true
      $bridge = Get-BridgeForTray $tray
      $tr = Get-Rect $tray
      if ($bridge -eq [IntPtr]::Zero -or $null -eq $tr) {
        if ((-not $idleBase -or (Test-CursorNear $tray)) -and $script:forms.ContainsKey($key) -and [TBG]::IsWindowVisible($script:forms[$key].Handle)) {
          [void][TBG]::ShowWindow($script:forms[$key].Handle, 0); Write-Log 'Blackout off (bridge missing).'
        }
        if (($now - $script:lastNoBridge).TotalSeconds -ge 30) { $script:lastNoBridge = $now; Write-Log ("No exact-size bridge for tray {0}; drift skipped." -f $key) }
        continue
      }
      $covered = $fs -or (Test-ForegroundCovers $tray)
      if ($covered -or $script:paused) { $script:prevEff.Remove($key) }
      # Log covered-pause transitions only, with the foreground window
      # named, so the next false pause is identified in the log.
      if (-not $script:coveredState.ContainsKey($key) -or $script:coveredState[$key] -ne $covered) {
        if ($script:coveredState.ContainsKey($key)) {
          if ($covered) {
            Write-Log ("Covered pause on: fullscreen={0} foreground {1}. Drift held." -f $fs, (Get-ForegroundInfo))
          } else {
            Write-Log ("Covered pause off: foreground {0}. Drift resumed." -f (Get-ForegroundInfo))
          }
        }
        $script:coveredState[$key] = $covered
      }

      # One hover sample per tray per pass, so the Clear decision, the drift
      # hover reset, and the blackout decision all use the same reading.
      $hoverNear = Test-CursorNear $tray
      $trayGeom = '{0},{1},{2}x{3}' -f $tr.L, $tr.T, $tr.W, $tr.H
      $clearFellBack = $script:clearFallback.ContainsKey($key) -and $script:clearFallback[$key] -eq $trayGeom
      $wantClear = $idleBase -and ($IdleMode -eq 'Clear') -and (-not $clearFellBack) -and (-not $covered) -and (-not $hoverNear)
      $wasClearParked = $script:clearIdleState.ContainsKey($key) -and $script:clearIdleState[$key]
      if ($wantClear) {
        # Clear idle: park the whole bridge one bar-height below its home
        # position. The parent clips it, so only the TranslucentTB clear
        # parent and the animated wallpaper remain in the bar rows. The
        # position check each pass re-parks it if Explorer moves it.
        $rr = Get-RelRect $bridge
        $isParked = ($null -ne $rr -and $rr.L -eq 0 -and $rr.T -eq $tr.H)
        if (-not $isParked -and $null -ne $rr) {
          if ($wasClearParked) {
            $script:parkResets++
            if ($script:parkResets -eq 1 -or $script:parkResets % 50 -eq 0) {
              Write-Log ("Explorer moved parked bridge to {0}; re-parked (count {1})" -f (Fmt $rr), $script:parkResets)
            }
          }
          $isParked = [bool](Set-Bridge $bridge 0 $tr.H $tr.W $tr.H)
        }
        if ($isParked -and -not ($script:clearVerified.ContainsKey($key) -and $script:clearVerified[$key] -eq $trayGeom)) {
          if (Test-TrayIsBottom $tray $tr) {
            $script:clearVerified[$key] = $trayGeom
          } else {
            # First-park verify guard, top and side taskbars only. The park
            # is trusted only if the bridge reads back at the parked spot
            # and its screen rect no longer overlaps the tray. Anything
            # else restores the content and falls back to Blackout below.
            $rrV = Get-RelRect $bridge
            $brV = Get-Rect $bridge
            $parkHidden = ($null -ne $rrV -and $rrV.L -eq 0 -and $rrV.T -eq $tr.H -and $rrV.W -eq $tr.W -and $rrV.H -eq $tr.H -and $null -ne $brV -and (($brV.L + $brV.W) -le $tr.L -or $brV.L -ge ($tr.L + $tr.W) -or ($brV.T + $brV.H) -le $tr.T -or $brV.T -ge ($tr.T + $tr.H)))
            if ($parkHidden) {
              $script:clearVerified[$key] = $trayGeom
              Write-Log ("Clear first-park verified on top or side taskbar. tray={0} bridge={1}" -f (Fmt $tr), (Fmt $brV))
            } else {
              $script:clearFallback[$key] = $trayGeom
              $clearFellBack = $true
              $script:clearIdleState[$key] = $false
              [void](Set-Bridge $bridge 0 0 $tr.W $tr.H)
              Write-Log ("Clear first-park verify FAILED on top or side taskbar. tray={0} relative={1} bridge={2}. Falling back to Blackout for this tray." -f (Fmt $tr), (Fmt $rrV), (Fmt $brV))
              $isParked = $false
              $wantClear = $false
            }
          }
        }
        # Parked is not a drift position: drop prevEff so the snap-back
        # detector never compares against a pre-park offset on unpark.
        $script:prevEff.Remove($key)
        if ($isParked -and -not $wasClearParked) {
          $script:clearIdleState[$key] = $true
          Write-Log ("Clear idle on (idle). reportedIdle={0}s ownIdle={1}s dwTime={2} tick={3} ok={4} covered={5} fs={6} lastReason={7} fg=[{8}]" -f $idle, $ownIdle, $idleDetail.DwTime, $idleDetail.Tick, $idleDetail.Ok, $covered, $fs, $script:lastReason, (Get-ForegroundInfo))
        }
      } elseif ($wasClearParked) {
        if ($script:paused -or $covered) {
          # The drift block below is held while paused or covered, so it
          # cannot unpark the bridge. Restore centered here, or the bridge
          # would stay parked under a fullscreen app or while paused. On a
          # failed move the parked flag stays set and the next pass retries.
          $rrU = Get-RelRect $bridge
          if ($null -ne $rrU -and $rrU.L -eq 0 -and $rrU.T -eq 0) {
            Write-Log 'Clear idle off (paused or covered; restored centered).'
            $script:clearIdleState[$key] = $false
            $script:prevEff.Remove($key)
          } else {
            [void](Set-Bridge $bridge 0 0 $tr.W $tr.H)
          }
        } else {
          Write-Log 'Clear idle off.'
          $script:clearIdleState[$key] = $false
          # Fall through to the drift block below, which restores the
          # centered (hover) or drifted position on this same pass. If that
          # move fails, its position check retries on the next pass.
        }
      }

      if (-not $wantClear -and -not $script:paused -and -not $covered) {
        # Hover reset: cursor near the bar centers the content so nothing is
        # clipped while he is looking at it; moving away resumes the drift.
        $hover = $hoverNear
        $effPhase = if ($hover) { 0 } else { $phase }
        $effLift = if ($hover) { 0 } else { $lift }
        $rr = Get-RelRect $bridge
        if ($null -ne $rr -and ($rr.L -ne $effPhase -or $rr.T -ne (-$effLift))) {
          # Genuine Explorer snap-back: bridge back at origin while we run an offset.
          $prevEffEntry = $script:prevEff[$key]
          if (-not $hover -and $rr.L -eq 0 -and $rr.T -eq 0 -and $prevEffEntry -and ($prevEffEntry.P -ne 0 -or $prevEffEntry.L -ne 0)) {
            $script:resets++
            if ($script:resets -eq 1 -or $script:resets % 50 -eq 0) {
              Write-Log ("Explorer snapped bridge back to origin; re-applied (count {0})" -f $script:resets)
            }
          }
          [void](Set-Bridge $bridge $effPhase (-$effLift) $tr.W $tr.H)
        }
        $script:prevEff[$key] = @{ P = $effPhase; L = $effLift }
      }

      if ($idleBase -and (($IdleMode -eq 'Blackout') -or $clearFellBack) -and -not $covered -and (-not $hoverNear)) {
        if (-not $script:forms.ContainsKey($key)) { $script:forms[$key] = New-BlackoutForm }
        $f = $script:forms[$key]
        [void][TBG]::SetWindowPos($f.Handle, [IntPtr](-1), $tr.L, $tr.T, $tr.W, $tr.H, 0x10)
        if (-not [TBG]::IsWindowVisible($f.Handle)) { [void][TBG]::ShowWindow($f.Handle, 4); Write-Log ("Blackout on (idle). reportedIdle={0}s ownIdle={1}s dwTime={2} tick={3} ok={4} covered={5} fs={6} lastReason={7} fg=[{8}]" -f $idle, $ownIdle, $idleDetail.DwTime, $idleDetail.Tick, $idleDetail.Ok, $covered, $fs, $script:lastReason, (Get-ForegroundInfo)) }
        [void][TBG]::SetWindowPos($f.Handle, [IntPtr](-1), $tr.L, $tr.T, $tr.W, $tr.H, 0x10)
      } elseif ($script:forms.ContainsKey($key) -and [TBG]::IsWindowVisible($script:forms[$key].Handle)) {
        [void][TBG]::ShowWindow($script:forms[$key].Handle, 0); Write-Log 'Blackout off.'
      }
    }

    if ((-not $script:paused) -and (-not $fs) -and ($script:forceShift -or ($now - $lastShift).TotalSeconds -ge $ShiftEverySeconds)) {
      $seqIdx++
      if ($seqIdx -ge $seq.Count) { $seq = @($range | Sort-Object { Get-Random }); $seqIdx = 0 }
      $phase = $seq[$seqIdx]
      $lift = if ($VerticalPixels -gt 0) { Get-Random -Minimum 0 -Maximum ($VerticalPixels + 1) } else { 0 }
      $lastShift = $now
      $script:forceShift = $false
    }
    foreach ($k in @($script:forms.Keys)) {
      if (-not $alive.ContainsKey($k)) { try { $script:forms[$k].Dispose() } catch {}; $script:forms.Remove($k) }
    }
    foreach ($k in @($script:clearIdleState.Keys)) {
      if (-not $alive.ContainsKey($k)) { $script:clearIdleState.Remove($k) }
    }
    foreach ($k in @($script:clearVerified.Keys)) {
      if (-not $alive.ContainsKey($k)) { $script:clearVerified.Remove($k) }
    }
    foreach ($k in @($script:clearFallback.Keys)) {
      if (-not $alive.ContainsKey($k)) { $script:clearFallback.Remove($k) }
    }
    Start-Sleep -Milliseconds 250
    $script:loopErrors = 0
    } catch {
      $script:loopErrors++
      Write-Log ("Loop iteration error #{0} at line {1}: {2}" -f $script:loopErrors, $_.InvocationInfo.ScriptLineNumber, $_.Exception.Message)
      if ($script:loopErrors -ge 20) { throw }
      Start-Sleep -Milliseconds 500
    }
  }
}
catch {
  Write-Log ("FATAL loop error at line {0}: {1}" -f $_.InvocationInfo.ScriptLineNumber, $_)
  throw
}
finally {
  foreach ($k in @($script:forms.Keys)) { try { $script:forms[$k].Dispose() } catch {} }
  $script:forms.Clear()
  foreach ($eid in 'GuardianPM','GuardianSS') { try { Unregister-Event -SourceIdentifier $eid -ErrorAction SilentlyContinue } catch {} }
  try { $ni.Visible = $false } catch {}
  try { $ni.Dispose() } catch {}
  try { Restore-All } catch { Write-Log ("Restore-All failed on exit: {0}" -f $_.Exception.Message) }
  Write-Log ("Exited cleanly. Failures this run: {0}. Explorer snap-backs re-applied: {1}, parked-bridge moves: {2}" -f $script:failCount, $script:resets, $script:parkResets)
  try { $mutex.ReleaseMutex() } catch {}
}