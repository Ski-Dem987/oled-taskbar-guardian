#Requires -Version 7.7
<#
  OLED Taskbar Guardian - bridge-drift build (Dec 18 2026)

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

  HONEST WEAR MATH: travel 32 rests nearly every column of a ~32px icon; travel 48
  (default) gives every column at least ~1/3 off-time. Drift spreads wear; it does not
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
           -IdleBlackoutSeconds 300 (0=off)  -AllMonitors
#>
param(
  [int]$ShiftEverySeconds = 75,
  [int]$TravelPixels = 96,
  [int]$VerticalPixels = 2,
  [int]$IdleBlackoutSeconds = 300,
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
  try { Add-Content -Path $LogPath -Value $line -Encoding UTF8 } catch {}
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
  $guardianArgs = "-ShiftEverySeconds $ShiftEverySeconds -TravelPixels $TravelPixels -VerticalPixels $VerticalPixels -IdleBlackoutSeconds $IdleBlackoutSeconds"
  if ($AllMonitors) { $guardianArgs += ' -AllMonitors' }
  $vbs = @"
Set shell = CreateObject("WScript.Shell")
shell.Run """$pwshPath"" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$PSCommandPath"" $guardianArgs", 0, False
"@
  Set-Content -LiteralPath $launcherPath -Value $vbs -Encoding ASCII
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
  [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO lii);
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
  $newEx = [IntPtr]($ex.ToInt64() -bor 0x00000020 -bor 0x08000000 -bor 0x00000080)
  [void][TBG]::SetWindowLongPtr($f.Handle, -20, $newEx)
  return $f
}

# Per-monitor-v2 DPI awareness so coordinates are real physical pixels (Win10 1703+).
try {
  if (-not [TBG]::SetProcessDpiAwarenessContext([IntPtr](-4))) { [void][TBG]::SetProcessDPIAware() }
} catch { try { [void][TBG]::SetProcessDPIAware() } catch {} }

$SWP_DRIFT = 0x1 -bor 0x4 -bor 0x10 -bor 0x200   # NOSIZE|NOZORDER|NOACTIVATE|NOOWNERZORDER (synchronous)
$SWP_TOP   = 0x1 -bor 0x2 -bor 0x10              # NOMOVE|NOSIZE|NOACTIVATE
$script:enumList = $null
$script:forms = @{}
$script:paused = $false
$script:exit = $false
$script:forceShift = $false
$script:failCount = 0
$script:resets = 0
$script:coveredState = @{}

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
  foreach ($h in $script:bridgeCandidates) {
    if ([TBG]::GetParent($h) -eq $tray) { return $h }
  }
  return [IntPtr]::Zero
}

function Set-Bridge([IntPtr]$bridge, [int]$x, [int]$y, [int]$w, [int]$h, [switch]$Verify) {
  $ok = [TBG]::SetWindowPos($bridge, [IntPtr]::Zero, $x, $y, 0, 0, $SWP_DRIFT)
  if (-not $ok) {
    $err = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    $script:failCount++
    Write-Log ("FAIL SetWindowPos bridge={0} target=({1},{2}) win32err={3} fail#{4}" -f $bridge, $x, $y, $err, $script:failCount)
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
    $bridge = Get-BridgeForTray $tray
    if ($bridge -eq [IntPtr]::Zero) { continue }
    $tr = Get-Rect $tray
    if ($tr) { [void](Set-Bridge $bridge 0 0 $tr.W $tr.H -Verify) }
  }
  foreach ($k in @($script:forms.Keys)) { if ($script:forms[$k].Visible) { $script:forms[$k].Hide() } }
}

function Get-IdleSeconds {
  $lii = New-Object 'TBG+LASTINPUTINFO'
  $lii.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf([type]'TBG+LASTINPUTINFO')
  if (-not [TBG]::GetLastInputInfo([ref]$lii)) { return 0 }
  $tick = [int64][Environment]::TickCount
  if ($tick -lt 0) { $tick += 4294967296 }
  $diff = $tick - [int64]$lii.dwTime
  if ($diff -lt 0) { $diff += 4294967296 }
  return [int]($diff / 1000)
}

function Test-Fullscreen {
  # QUNS can keep reporting fullscreen after a game closes while focus is
  # back on the desktop or taskbar. Shell focus is never a fullscreen app,
  # so it must override QUNS or drift stays held on the desktop view.
  $fg = [TBG]::GetForegroundWindow()
  if ($fg -ne [IntPtr]::Zero) {
    $fgClass = Get-WindowClass $fg
    if ($fgClass -in @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd', 'XamlExplorerHostIslandWindow')) { return $false }
  }
  $s = 0
  [void][TBG]::SHQueryUserNotificationState([ref]$s)
  return ($s -eq 2 -or $s -eq 3 -or $s -eq 4)  # busy / D3D fullscreen / presentation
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
  if ($fgClass -in @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd')) { return $false }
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
    $f.Bounds = New-Object System.Drawing.Rectangle($tr.L, $tr.T, $tr.W, $tr.H)
    $f.Show()
    [void][TBG]::SetWindowPos($f.Handle, [IntPtr](-1), 0, 0, 0, 0, $SWP_TOP)
    Write-Log '  blackout strip shown for 2s - you should see a solid black band over the taskbar.'
    Wait-Pump 2000
    $f.Hide(); $f.Dispose()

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
Write-Log ("Started bridge drift. Travel={0} (+/-{1}) Vertical={2} ShiftEvery={3}s IdleBlackout={4}s AllMonitors={5}" -f $TravelPixels, $half, $VerticalPixels, $ShiftEverySeconds, $IdleBlackoutSeconds, $AllMonitors.IsPresent)

# ---- main loop ------------------------------------------------------------
$range = if ($half -ge 1) { (-$half)..$half } else { @(0) }
$seq = @($range | Sort-Object { Get-Random })
$seqIdx = 0
$phase = 0
$lift = 0
$lastShift = [DateTime]::UtcNow

try {
  while (-not $script:exit) {
    [System.Windows.Forms.Application]::DoEvents()
    $now = [DateTime]::UtcNow
    $fs = Test-Fullscreen
    $idle = Get-IdleSeconds
    $blackoutBase = ($IdleBlackoutSeconds -gt 0) -and ($idle -ge $IdleBlackoutSeconds) -and (-not $fs) -and (-not $script:paused)
    $alive = @{}
    foreach ($tray in (Get-TrayWindows)) {
      $bridge = Get-BridgeForTray $tray
      if ($bridge -eq [IntPtr]::Zero) { continue }
      $tr = Get-Rect $tray
      if ($null -eq $tr) { continue }
      $key = $tray.ToString()
      $alive[$key] = $true
      $covered = $fs -or (Test-ForegroundCovers $tray)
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

      if (-not $script:paused -and -not $covered) {
        # Hover reset: cursor near the bar centers the content so nothing is
        # clipped while he is looking at it; moving away resumes the drift.
        $hover = Test-CursorNear $tray
        $effPhase = if ($hover) { 0 } else { $phase }
        $effLift = if ($hover) { 0 } else { $lift }
        $rr = Get-RelRect $bridge
        if ($null -ne $rr -and ($rr.L -ne $effPhase -or $rr.T -ne (-$effLift))) {
          # Genuine Explorer snap-back: bridge back at origin while we run an offset.
          if (-not $hover -and $rr.L -eq 0 -and $rr.T -eq 0 -and ($phase -ne 0 -or $lift -ne 0)) {
            $script:resets++
            if ($script:resets -eq 1 -or $script:resets % 50 -eq 0) {
              Write-Log ("Explorer snapped bridge back to origin; re-applied (count {0})" -f $script:resets)
            }
          }
          [void](Set-Bridge $bridge $effPhase (-$effLift) $tr.W $tr.H)
        }
      }

      if ($blackoutBase -and -not $covered -and -not (Test-CursorNear $tray)) {
        if (-not $script:forms.ContainsKey($key)) { $script:forms[$key] = New-BlackoutForm }
        $f = $script:forms[$key]
        $f.Bounds = New-Object System.Drawing.Rectangle($tr.L, $tr.T, $tr.W, $tr.H)
        if (-not $f.Visible) { $f.Show(); Write-Log 'Blackout on (idle).' }
        [void][TBG]::SetWindowPos($f.Handle, [IntPtr](-1), 0, 0, 0, 0, $SWP_TOP)
      } elseif ($script:forms.ContainsKey($key) -and $script:forms[$key].Visible) {
        $script:forms[$key].Hide(); Write-Log 'Blackout off.'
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
      if (-not $alive.ContainsKey($k)) { $script:forms[$k].Dispose(); $script:forms.Remove($k) }
    }
    Start-Sleep -Milliseconds 250
  }
}
finally {
  foreach ($k in @($script:forms.Keys)) { $script:forms[$k].Dispose() }
  $script:forms.Clear()
  $ni.Visible = $false
  $ni.Dispose()
  Restore-All
  Write-Log ("Exited cleanly. Failures this run: {0}. Explorer snap-backs re-applied: {1}" -f $script:failCount, $script:resets)
  $mutex.ReleaseMutex()
}