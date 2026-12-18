# OLED Taskbar Guardian

Keep your Windows 11 taskbar visible on an OLED monitor, without burning it in.

## Why I built this

Ok so every OLED guide says auto-hide the taskbar or ur gonna burn it in. I tried auto-hide, I hate it lol. I wanna glance down and see my clock and icons, not go fishing with the mouse every time.

So I built this. One PowerShell script that slides the taskbar content left and right inside the normal bar, snaps back to center when u hover, and blacks the bar out when u walk away. Not gonna promise zero burn in, anyone who promises that is lying. It just stops the exact same sharp image sitting on the same pixels all day.

The rest of this readme is the nerdy stuff, how it works, the math, the options. If u just wanna try it, scroll to Quick start.

The standard advice for OLED owners is to auto-hide the taskbar and suffer. OLED Taskbar Guardian takes a different approach: it slowly drifts the taskbar *content* (weather widget, Start button, icons, system tray, and clock) left and right inside the stock, full-width taskbar, so no icon sits on the same pixels all day. Hover over the taskbar and the content instantly centers itself, so nothing is ever clipped while you are actually looking at it. Walk away, and after 5 minutes idle a black band covers the bar to rest those pixels completely.

## How it works

On current Windows 11 builds, Explorer actively defends the taskbar window's position. Moving the top-level `Shell_TrayWnd` window does not work; it snaps back instantly. Tools built on that approach cannot work on these builds.

The live renderer is a child window, `Windows.UI.Composition.DesktopWindowContentBridge`. Moving *that* child shifts the entire visible taskbar as one piece, and it stays put. This was verified geometrically and visually on Windows 11 26H2 (build 26300). The Guardian drifts only that child, inside the stock taskbar. The parent bar never moves, nothing resizes, and the work area is untouched.

## The honest wear math

An icon glyph is about 32 pixels wide. If the drift travel is smaller than the glyph, a core of columns stays lit 100% of the time. Travel has to exceed the glyph width before every column gets rest.

| Travel | Worst column lit | Worst column rest |
|---|---|---|
| 0 (stock) | 100% | 0% |
| 48 px | ~67% | ~33% |
| 96 px (default) | ~34% | ~66% |
| 128 px | ~25% | ~75% |

The default travel is 96 pixels total, centered (plus or minus 48), with phases drawn in shuffled order so every position in the range is used equally. At the extremes a gap opens on one side and the opposite edge clips into the weather widget or clock. That is exactly why the hover reset exists: move your cursor to the taskbar and the content centers within about a quarter second, fully visible. Move away and the drift resumes.

No software can promise no burn-in ever. This removes the sharp static-image mechanism, spreads wear across a wide band, and rests the pixels completely when you are idle. Your panel's own compensation cycles, sensible brightness, and warranty remain the backstop.

## Features

- **Bridge drift**: content drifts plus or minus 48 pixels by default, one step every 75 seconds, shuffled so wear spreads evenly.
- **Hover reset**: cursor near the taskbar centers the content immediately. Nothing is clipped while you look at it.
- **Vertical micro-lift**: content lifts 0 to 2 pixels, randomized, so horizontal edges and icon underlines do not sit on one row.
- **Idle blackout**: after 300 seconds without input, an opaque black strip covers the taskbar band. Any input, or the pointer approaching the bar, removes it. Never during fullscreen or borderless-fullscreen games and video.
- **Watchdog**: if Explorer snaps the content back, the Guardian re-applies the drift and logs it. Failures are never silent; everything is logged beside the script.
- **Tray icon**: Pause, Shift now, and Exit (restores the stock taskbar) from the system tray.
- **Recovery**: clean exit and pause restore the stock bar. If the process was killed, run with `-Restore`, or simply start it again.
- **Primary monitor only** by default, so a secondary LCD is untouched. `-AllMonitors` opts in.

## Requirements

- Windows 11 with the stock taskbar, auto-hide **off**.
- PowerShell 7.7.1 or above (`pwsh`). Windows PowerShell 5.1 is not supported.
- Pairs well with [TranslucentTB](https://github.com/CharlesMilette/TranslucentTB) set to clear, dark mode, moderate SDR brightness, a short screen-off timeout, and your monitor's standby pixel refresh left enabled.
- Do not run RoundedTB or other taskbar resizers alongside it.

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

A shield icon appears in the system tray. Right-click it for Pause, Shift now, and Exit.

4. Once you are happy, start it with Windows:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -Install
```

Remove the startup entry any time with `-Uninstall`. Recover a shifted bar after a killed process with `-Restore`.

## Options

| Option | Default | Meaning |
|---|---|---|
| `-TravelPixels` | 96 | Total drift range, centered. 96 means plus or minus 48. |
| `-VerticalPixels` | 2 | Maximum upward micro-lift in pixels. 0 disables. |
| `-ShiftEverySeconds` | 75 | Seconds between drift steps. |
| `-IdleBlackoutSeconds` | 300 | Idle seconds before the blackout band. 0 disables. |
| `-AllMonitors` | off | Drift every taskbar, not just the primary. |
| `-Test` | | Smoke test with visual holds and a failure count. |
| `-Restore` | | One-shot restore to the stock taskbar. |
| `-Install` / `-Uninstall` | | Add or remove the start-with-Windows entry. |

Example, gentler drift with a longer blackout delay:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\OLEDTaskbarGuardian.ps1 -TravelPixels 64 -IdleBlackoutSeconds 600
```

## Notes and limitations

- The taskbar background itself does not move, only the content on it. A clear taskbar over an animated wallpaper, for example with [TranslucentTB](https://github.com/CharlesMilette/TranslucentTB) and Wallpaper Engine, keeps those background pixels changing too.
- Wider elements such as the clock text block span more than the travel range, so some columns under them always have some content. The bright pixels still move as digits change and drift.
- If anything ever looks wrong, `-Restore` or restarting Explorer returns the stock taskbar. No system files are changed.

## License

MIT. Free to use, share, and improve. If it saves your panel, pass it on to another OLED owner.

## Support

OLED Taskbar Guardian is free, and always will be. If it saves your panel and you want to buy me a coffee, you can do that here: [paypal.me/SkiDemLabs](https://www.paypal.me/SkiDemLabs). No pressure, and a star on the repository helps other OLED owners find it just as much.
