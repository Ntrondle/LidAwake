# LidAwake

A lightweight native macOS menu bar app that toggles lid-closed sleep (`pmset -a disablesleep`) **only with a timer limit** so you never forget to re-enable normal sleep.

## What It Runs
- **Disable lid-closed sleep:** `sudo pmset -a disablesleep 1`
- **Re-enable normal sleep:** `sudo pmset -a disablesleep 0`

## Features
- **Live menu bar status & countdown:** Shows `moon.zzz` when normal sleep is active, or `sun.max.fill` + live countdown (`MM:SS` / `H:MM:SS`) while lid-closed sleep is disabled.
- **Quick presets + custom timer:** 15m, 30m, 1h, 2h, 4h, 8h, or custom hours/minutes, plus `+15m` / `+30m` / `+1h` extensions while active.
- **Automatic expiry even with the lid closed:** One-click setup installs a tightly scoped `/etc/sudoers.d/lidawake` rule (validated with `visudo -cf`) allowing **only** `/usr/bin/pmset -a disablesleep 1` and `/usr/bin/pmset -a disablesleep 0` without a password prompt. Can be removed in one click from **Options**.
- **Safety guardrails:**
  - Syncs against `pmset -g` every 30 seconds when idle (5 seconds while active), on menu open, and on system wake; pauses the 1-second tick timer when idle.
  - Detects if `disablesleep 1` was enabled manually in Terminal (shows a `No Timer` warning and lets you turn it off or attach a timer).
  - Persists the expiry timestamp so if the app restarts after expiry, it immediately restores normal sleep.
  - Re-enables normal sleep when quitting the app (configurable in **Options**).
  - Optional 5-minute warning and expiry macOS notifications + Launch at Login toggle.

## Building

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh --install
open /Applications/LidAwake.app
```
