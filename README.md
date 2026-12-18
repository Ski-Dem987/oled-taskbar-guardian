# OLED Taskbar Guardian

![Preview](guardian-preview-small.gif)

Preview sped up demo shifting every 5 sec so u can see it, real one shifts every 75 sec and centers on hover. TranslucentTB went solid cuz the recording window was open, normally its clear over the wallpaper.

Keep your Windows 11 taskbar visible on an OLED monitor, without burning it in.

## Why I built this

Ok so every OLED guide says auto hide the taskbar or ur gonna burn it in. I tried auto hide, I hate it lol. I wanna glance down and see my clock and icons, not go fishing with the mouse every time.

So I built this. One PowerShell script that slides the taskbar content, weather, Start, icons, tray, clock, left and right inside the normal bar, snaps back to center when u hover, and blacks the bar out when u walk away. Not gonna promise zero burn in, anyone who promises that is lying. It just stops the exact same sharp image sitting on the same pixels all day.

The rest of this readme is the nerdy stuff, how it works, the math, the options. If u just wanna try it, scroll to Quick start.

## How it works

Nerdy bit. U cant just move the taskbar window, Windows snaps it right back instantly. Trust me, I tried, Explorer defends that window hard on current Windows 11 builds. Tools built on moving the top level `Shell_TrayWnd` window just dont work anymore.

The actual visible bar is rendered by a child window inside it, `Windows.UI.Composition.DesktopWindowContentBridge`. Move that child and the whole taskbar content shifts as one piece, and it stays put. Verified on my rig, Windows 11 26H2 build 26300, geometrically and visually. So the Guardian only drifts that child, inside the stock bar. Parent bar never moves, nothing resizes, work area untouched.

## The honest wear math

Why 96 pixels total travel? Heres the math that made me pick it. An icon glyph is about 32 pixels wide. Drift less than that and a core of columns stays lit 100% of the time, which kinda defeats the whole point. Travel has to beat the glyph width before every column gets rest.

| Travel | Worst column lit | Worst column rest |
|---|---|---|
| 0 (stock) | 100% | 0% |
| 48 px | ~67% | ~33% |
| 96 px (default) | ~34% | ~66% |
| 128 px | ~25% | ~75% |

Default is 96 total, centered, so plus or minus 48, and the positions are shuffled so every spot in the range gets used equally. At the extremes a gap opens on one side and the other edge clips into the weather or clock a bit. Thats exactly why hover reset exists, mouse near the taskbar and it centers in about a quarter second, fully visible. Move away and drift resumes.

No software can promise no burn in ever. This removes the sharp static image, spreads the wear out, and rests the pixels completely when ur idle. Ur panels own compensation cycles, sensible brightness, and warranty are still the backstop.

## Features

**Bridge drift**: Content drifts plus or minus 48 pixels by default, one step every 75 seconds, shuffled so wear spreads evenly.
**Hover reset**: Mouse near the taskbar, content snaps to center. Nothing clipped while ur looking at it.
**Vertical micro lift**: Content lifts 0 to 2 pixels, randomized, so horizontal edges and icon underlines dont sit on one row all day.
**Idle blackout**: After 300 seconds with no input, a black strip covers the taskbar band. Any input, or ur pointer coming near the bar, removes it. Never during fullscreen or borderless games and video.
**Watchdog**: If Explorer snaps the content back, Guardian reapplies the drift and logs it. Failures are never silent, everything logs beside the script.
**Tray icon**: Pause, Shift now, and Exit (restores stock taskbar) from the system tray.
**Recovery**: Clean exit and pause restore the stock bar. If the process got killed, run with `-Restore`, or just start it again.
**Primary monitor only** by default, so a secondary LCD is untouched. `-AllMonitors` opts in.

## Requirements

Windows 11 with the stock taskbar, auto hide **off**.
PowerShell 7.7.1 or above (`pwsh`). Windows PowerShell 5.1 is not supported, dont use it.
Pairs well with [TranslucentTB](https://github.com/CharlesMilette/TranslucentTB) set to clear, dark mode, moderate SDR brightness, short screen off timeout, and ur monitors standby pixel refresh left enabled.
Dont run RoundedTB or other taskbar resizers alongside it.

## Quick start

1. Download `OLEDTaskbarGuardian.ps1` into a permanent folder, for example `C:\Tools\OLEDTaskbarGuardian`.
2. Run the smoke test first and watch the taskbar through the sequence:

```powershell
cd C:\Tools\OLEDTaskbarGuardian
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -Test
```

The test shifts to both extremes, holds the vertical lift, shows the blackout band for 2 seconds, restores, and reports a failure count. It should end with `Failures: 0`.

3. Run it live:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\Tools\OLEDTaskbarGuardian\OLEDTaskbarGuardian.ps1
```

A shield icon shows up in the system tray. Right click it for Pause, Shift now, and Exit.

4. Once ur happy with it, start it with Windows:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -Install
```

Remove the startup entry any time with `-Uninstall`. Recover a shifted bar after a killed process with `-Restore`.

## Options

| Option | Default | Meaning |
|---|---|---|
| `-TravelPixels` | 96 | Total drift range, centered. 96 means plus or minus 48. |
| `-VerticalPixels` | 2 | Maximum upward micro lift in pixels. 0 disables. |
| `-ShiftEverySeconds` | 75 | Seconds between drift steps. |
| `-IdleBlackoutSeconds` | 300 | Idle seconds before the blackout band. 0 disables. |
| `-AllMonitors` | off | Drift every taskbar, not just the primary. |
| `-Test` | | Smoke test with visual holds and a failure count. |
| `-Restore` | | One shot restore to the stock taskbar. |
| `-Install` / `-Uninstall` | | Add or remove the start with Windows entry. |

Example, gentler drift with a longer blackout delay:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -TravelPixels 64 -IdleBlackoutSeconds 600
```

## Notes and limitations

The taskbar background itself doesnt move, only the content on it. Clear taskbar over an animated wallpaper, like [TranslucentTB](https://github.com/CharlesMilette/TranslucentTB) plus Wallpaper Engine, keeps those background pixels changing too. Thats how I run it.
Wider stuff like the clock text block spans more than the travel range, so some columns under it always have some content. Bright pixels still move as digits change and drift tho.
If anything ever looks wrong, `-Restore` or restarting Explorer brings back the stock taskbar. No system files are changed, ever.

## License

MIT. Free to use, share, and improve. If it saves ur panel, pass it on to another OLED owner.

## Support

Its free and always will be. If it saves ur panel and u wanna buy me a coffee, u can do that here: [paypal.me/SkiDemLabs](https://www.paypal.me/SkiDemLabs). No pressure, a star on the repo helps other OLED ppl find it just as much.
