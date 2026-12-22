# OLED Taskbar Guardian

Keep your Windows 11 taskbar visible on an OLED monitor, without burning it in.

## Why I built this

Ok so every OLED guide says auto hide the taskbar or ur gonna burn it in. I tried auto hide, I hate it lol. I wanna glance down and see my clock and icons, not go fishing with the mouse every time.

So I built this. One PowerShell script that slides the taskbar content, weather, Start, icons, tray, clock, left and right inside the normal bar, snaps back to center when u hover, and rests the bar when u walk away. By default it blacks the bar out. If u run a clear taskbar over an animated wallpaper, the new Clear mode makes the icons and clock vanish instead, so ur wallpaper just keeps moving through where the bar was. No black band. Not gonna promise zero burn in, anyone who promises that is lying. It just stops the exact same sharp image sitting on the same pixels all day.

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
**Idle blackout (default)**: After 300 seconds with no input, a black strip covers the taskbar band. Any input, or ur pointer coming near the bar, removes it. Never during fullscreen or borderless games and video. Maximized windows still drift and blackout, since the taskbar stays visible there.
**Clear idle (new in v0.3.0, opt in)**: Run with `-IdleMode Clear` if u use TranslucentTB set to clear over an animated wallpaper, like Wallpaper Engine. At idle the whole taskbar content parks out of the bar, so only ur moving wallpaper shows. Hover or any input brings it back centered. Blackout is still the default and still the safer pick if ur wallpaper has bright static bits sitting in the taskbar rows. On a top or side taskbar, the first Clear park gets verified before Guardian trusts it, and if that check fails that bar falls back to blackout and logs why.
**Watchdog**: If Explorer snaps the content back, Guardian reapplies the drift and logs it. One bad loop iteration is logged with its line number and survives. Failures are never silent, everything logs beside the script.
**Tray icon**: Pause, Shift now, and Exit (restores stock taskbar) from the system tray.
**Desktop launcher**: `-CreateDesktopShortcut` puts an OLED Taskbar Guardian icon on ur desktop that runs it with no PowerShell window left open. PowerShell still runs hidden in the background, thats normal, stop Guardian from the tray icon.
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

The test shifts to both extremes, holds the vertical lift, shows the blackout band for 2 seconds, restores, and reports a failure count. It should end with `Failures: 0`. To see Clear mode in the test too, add `-IdleMode Clear` and watch for the icons and clock to vanish for a few seconds with ur wallpaper showing through, then come back.

3. Make a desktop icon and run it live from there:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -CreateDesktopShortcut
```

Then double click the **OLED Taskbar Guardian** icon on ur desktop. No PowerShell window stays open, Windows Terminal likes to ignore hidden window requests so the icon launches it properly hidden. PowerShell still runs in the background, thats how Guardian works, dont kill it in Task Manager. A shield icon shows up in the system tray or tray overflow. Right click it for Pause, Shift now, and Exit.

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
| `-IdleBlackoutSeconds` | 300 | Idle seconds before the idle mode kicks in. 0 disables. |
| `-IdleMode` | Blackout | `Blackout` covers the bar with a black strip at idle. `Clear` parks the content out of the bar instead, for TranslucentTB clear over an animated wallpaper. |
| `-AllMonitors` | off | Drift every taskbar, not just the primary. |
| `-Test` | | Smoke test with visual holds and a failure count. |
| `-Restore` | | One shot restore to the stock taskbar. |
| `-CreateDesktopShortcut` | | Put a desktop icon on ur desktop that launches Guardian hidden, no PowerShell window. |
| `-Install` / `-Uninstall` | | Add or remove the start with Windows entry. Starts hidden too. |

Example, gentler drift with a longer blackout delay:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -TravelPixels 64 -IdleBlackoutSeconds 600
```

Example, Clear idle with TranslucentTB clear and an animated wallpaper:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -IdleMode Clear
```

Add the same options to `-Install` or `-CreateDesktopShortcut` and the hidden launcher remembers them.

## Notes and limitations

The taskbar background itself doesnt move, only the content on it. Clear taskbar over an animated wallpaper, like [TranslucentTB](https://github.com/CharlesMilette/TranslucentTB) plus Wallpaper Engine, keeps those background pixels changing too. Thats how I run it, with `-IdleMode Clear` so idle has no black band either. Clear only rests the pixels if ur wallpaper actually moves in the taskbar rows. Static bright wallpaper bits there are exactly what Blackout mode is for.
Wider stuff like the clock text block spans more than the travel range, so some columns under it always have some content. Bright pixels still move as digits change and drift tho.
If anything ever looks wrong, `-Restore` or restarting Explorer brings back the stock taskbar. No system files are changed, ever.
Only the primary taskbar drifts by default. A second screen, or a spacedesk screen, keeps its stock taskbar unless u run with `-AllMonitors`. That part is expected, not a bug lol.

## Changelog

**v0.3.0** Dec 22, 2026. Clear idle mode is here. If u run TranslucentTB clear over an animated wallpaper, `-IdleMode Clear` parks the taskbar content out of the bar when u go idle, so the wallpaper shows through with no icons, no clock, and no black band. Hover brings it all back centered. Blackout is still the default, nothing changes unless u opt in. Top and side taskbars get a first park check, and if Guardian cant verify the content actually hid, that bar falls back to blackout instead of trusting it. Tested on my rig with Wallpaper Engine showing through, live idle runs, and an overnight sleep and wake. The bar came back with content present and never cleared while I was using the PC.

**v0.2.0** Dec 20, 2026. Big fix release. Fixed the taskbar going black instantly after sleep, maximized windows drift instead of pausing, fullscreen pause checks the window really covers the monitor, one bad loop iteration logs and survives instead of killing Guardian silently, blackout strip is layered and truly click through, log rotation at 1 MB.


**v0.1.2** Dec 19, 2026. Found a dumb bug on day one. After closing a game, the drift could stay stuck in the center while the desktop had focus, because the desktop itself covers the whole monitor and Guardian counted it as a fullscreen app. TranslucentTB clear was innocent the whole time. The desktop and shell windows no longer count as fullscreen, and the log now names the foreground window whenever a covered pause starts or stops, so the next false pause names its culprit instead of leaving us guessing. Tested live Dec 19 with TranslucentTB clear on desktop and after a fullscreen game, spacedesk connect and disconnect, scale and resolution round trips, hidden desktop icon launch, and restart autostart. Desktop icons scattered during scale and resolution changes, then recovered back at 2560 by 1440 and 125 percent. Also new in v0.1.2, `-CreateDesktopShortcut` makes a desktop icon that launches Guardian with no PowerShell window left open, because Windows Terminal was ignoring the hidden window request and leaving a terminal sitting there lol. Start with Windows uses the same hidden launcher now.

## License

MIT. Free to use, share, and improve. If it saves ur panel, pass it on to another OLED owner.

## Support

Its free and always will be. If it saves ur panel and u wanna buy me a coffee, u can do that here: [paypal.me/SkiDemLabs](https://www.paypal.me/SkiDemLabs). No pressure, a star on the repo helps other OLED ppl find it just as much.
