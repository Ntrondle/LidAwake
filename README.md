<div align="center">

<img src="assets/icon.png" width="100" height="100" alt="LidAwake icon" />

# LidAwake

**Lightweight native macOS menu bar app to disable lid-closed sleep (`pmset -a disablesleep`) on a safety timer.**

[Download](https://github.com/Ntrondle/LidAwake/releases/latest) · [Actions Builds](https://github.com/Ntrondle/LidAwake/actions)

<br />

<img src="assets/screenshot.png" alt="LidAwake menu bar popovers showing idle preset picker and active HH:mm countdown" width="88%" />

</div>

## What It Runs

- **Disable lid-closed sleep:** `sudo pmset -a disablesleep 1`
- **Re-enable normal sleep:** `sudo pmset -a disablesleep 0` (and puts the Mac to sleep immediately if the lid is closed and not in AC clamshell desktop mode)

## Install

Download `LidAwake.dmg` (or `LidAwake-macos-arm64.zip`) from **[GitHub Releases](https://github.com/Ntrondle/LidAwake/releases/latest)** or the latest **[Actions build](https://github.com/Ntrondle/LidAwake/actions)** and drag `LidAwake.app` to `/Applications`.

## Features

- **Live menu bar status & `HH:mm` countdown** — shows `moon.zzz` when normal sleep is active, or `sun.max.fill` + `HH:mm` countdown while lid-closed sleep is disabled.
- **Quick presets + integrated custom timer** — `15m`, `30m`, `1h`, `2h`, `4h`, or **Custom** in-place inside the preset grid, plus `+15m` / `+30m` / `+1h` extensions while active.
- **Automatic expiry even with the lid closed** — one-click setup installs a `visudo`-validated rule at `/etc/sudoers.d/lidawake` scoped strictly to `/usr/bin/pmset -a disablesleep 1`, `0`, and `sleepnow`, and immediately puts the Mac to sleep on expiry when the lid is closed. Removable in one click under **Options**.
- **Low-power safety guardrails** — pauses the tick timer when idle and syncs against `pmset -g` every 30s when idle (5s while active), on menu open, and on wake; detects external `disablesleep 1` overrides; persists expiry timestamps across restarts; re-enables normal sleep on quit.

## Build from source

Built in native Swift (SwiftUI + AppKit) with zero external dependencies.

```sh
./scripts/build-app.sh --install   # Test, build, and install to /Applications/LidAwake.app
./scripts/build-app.sh --dmg       # Also create build/LidAwake.dmg
python3 scripts/make_icon.py       # Regenerate assets/icon.png and assets/LidAwake.icns
python3 scripts/screenshot.py      # Regenerate assets/screenshot.png
```
