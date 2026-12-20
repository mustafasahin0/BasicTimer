# AGENTS.md — BasicTimer

Guide for coding agents and contributors working on **BasicTimer** — a free, open-source, single-file **Pure Objective-C + C** macOS menu bar countdown and Pomodoro timer engineered to sit at the native macOS memory and CPU floor.

---

## Non-Negotiable Engineering Guardrails

Every change MUST preserve BasicTimer's zero-bloat architecture (enforced in `.github/workflows/ci.yml` and `.github/workflows/release.yml`):

- **Single-file Pure Objective-C + C** (`BasicTimer.m`, `clang`, `-Os -flto -fvisibility=hidden -Wall -Wextra -Werror -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=13.0`, `LSUIElement = true`).
- **Forbidden**: Swift, SwiftUI, Electron, `NSTextField` / `NSTextView` / TextKit / Spellcheck / ICU, `NSMenu`, `NSURLSession` / `CFNetwork`, `NSSound` / `CoreAudio`, third-party dependencies, Dock icons, or 1–60 Hz polling timers when idle or when > 1 minute remains.
- **Allowed linked libraries only** (strict 8-library `otool -L` CI guardrail): `AppKit`, `CoreText`, `QuartzCore`, `Foundation`, `CoreFoundation`, `CoreGraphics`, `libobjc.A`, `libSystem.B`.
- **Targets & CI Caps**: Universal binary (`arm64` + `x86_64`) **≤ 300 KB** (`307,200 B`), **`~13 MB` physical footprint** (`~0.1%` RAM), **`0.0%` CPU** when idle or > 1 minute remaining.

---

## Repository Map

- `BasicTimer.m` — Entire application:
  - Pure-C out-of-process GitHub Releases update checker (`/usr/bin/curl`).
  - Pure-C time parser (`parse_time_seconds`, `@HH:MM` target clock times, `+5`/`-5` adjustments, shorthands, preset persistence) and formatter.
  - `TimerDisplayView` — Direct `CALayer` glyph-atlas menubar renderer + 1.5px progress hairline.
  - `KeyPanel` & `InputView` — Ephemeral CoreGraphics popover (no TextKit).
  - `AppDelegate` — Adaptive `dispatch_source_t` scheduler, sleep/clock-jump recovery, finish pulse animation, and `basictimer://` URL scheme handler.
- `tests/test_basictimer.m` — Pure-C unit test suite (`#define BASICTIMER_TEST_HARNESS 1` + `#include "../BasicTimer.m"`).
- `Info.plist` & `Makefile` — Bundle metadata (`basictimer://` scheme, version) and build/test/DMG/icon targets.
- `Resources/AppIcon.icns` — Official Apple `iconutil` Retina app icon.
- `scripts/make_icon.m` & `scripts/make_preview.m` — Reproducible icon and README/web preview generators.
- `docs/` — GitHub Pages landing page & interactive web demo (`index.html`, `llms.txt`, `icon.png`, `preview.png`, `robots.txt`, `sitemap.xml`).
- `CHANGELOG.md` — Source of truth for GitHub Release notes (auto-extracted by `.github/workflows/release.yml`).

---

## Architecture Invariants (Do Not Regress)

1. **Direct `CALayer` glyph-atlas rendering**: Digits are pre-rendered once into a Retina sprite sheet (~46 KB) and updated by swapping `CALayer.contentsRect` only on changed slots. Never switch to `NSStatusBarButtonCell` / `NSTextField` string redraws (avoids Auto Layout, `FBSScene` IPC, and CoreText redraw churn).
2. **Adaptive one-shot `dispatch_source_t` wakeups**: Fire **once per minute** while > 1 minute remains, switch to **1-second ticks** only in the final minute (or while the popover is open for live `MM:SS` peek), and cancel the timer completely when paused or at `00:00`.
3. **Sleep & clock-jump resilience**: Keep `CLOCK_MONOTONIC_RAW` for live countdown accuracy, `CLOCK_REALTIME` for restart/reboot persistence (`NSUserDefaults`), and observers for `NSWorkspaceDidWakeNotification` + `NSSystemClockDidChangeNotification`.
4. **Ephemeral zero-TextKit popover + heap trimming**: Create `KeyPanel` / `InputView` lazily on open, deallocate immediately on close, and call `malloc_zone_pressure_relief(NULL, 0)` to return dirty pages to the OS.
5. **Out-of-process update check**: Keep `posix_spawn("/usr/bin/curl", ["--proto", "=https", "--max-redirs", "0", "-sI", ...])` so `CFNetwork`/`NSURLSession` is never linked or loaded into RAM.
6. **Single-file unit testability**: Keep `#ifndef BASICTIMER_TEST_HARNESS` guarding `main()` at the bottom of `BasicTimer.m` so `tests/test_basictimer.m` can `#include "../BasicTimer.m"` and unit-test static C parser/formatter/update helpers directly.
7. **Native `.icns` via `iconutil`**: Regenerate `Resources/AppIcon.icns` and `docs/icon.png` exclusively via `make icon` (`iconutil -c icns`) so Finder List View (16px/32px) and Gallery View both render crisply.
8. **Respect macOS Reduce Motion & accessibility**: Keep finish alert animations honoring `NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion`.

---

## Build, Test & Verification Commands

```bash
# Run pure-C unit tests (parser, bounds, formatter, presets, update checker)
make test

# Strict universal build (matches CI flags & -Werror)
make universal CFLAGS="-Os -flto -fvisibility=hidden -Wall -Wextra -Werror -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=13.0"

# Verify signature, <= 300 KB size, and strict 8-library otool -L guardrail
codesign --verify --deep --strict BasicTimer.app
stat -f%z BasicTimer.app/Contents/MacOS/BasicTimer
otool -L BasicTimer.app/Contents/MacOS/BasicTimer

# Package universal DMG / regenerate app icon
make dmg
make icon
```

For runtime profiling after UI or rendering edits, check a settled process via `vmmap -summary <pid>` (`Physical footprint`) and `ps -o pid,pcpu,pmem,rss -p <pid>`.

---

## Release & Documentation Checklist

1. Bump version in `Makefile` (`VERSION`), `Info.plist` (`CFBundleShortVersionString` / `CFBundleVersion`), and download/version references in `README.md`, `docs/index.html`, and `docs/llms.txt`.
2. Add a matching `## [X.Y.Z] - YYYY-MM-DD` section at the top of `CHANGELOG.md` (auto-published by `.github/workflows/release.yml`).
3. Keep unsigned open-source installation docs using standard macOS **System Settings → Privacy & Security → Open Anyway** (never recommend `--no-quarantine` or `xattr` commands).
4. Keep the interactive web demo in `docs/index.html` and `docs/preview.png` (`scripts/make_preview.m`) aligned with real app behavior, then tag and push (`git tag -a vX.Y.Z -m "BasicTimer vX.Y.Z" && git push origin main vX.Y.Z`).
