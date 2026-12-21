<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="BasicTimer App Icon" />
</p>

<h1 align="center">BasicTimer</h1>

<p align="center">
  A free, open-source, ultra-minimal native macOS menu bar countdown &amp; Pomodoro timer.<br/>
  Pure Objective-C · 13 MB physical footprint · 0.0% idle CPU · 220 KB Universal Binary · Zero dependencies.
</p>

<p align="center">
  <a href="https://github.com/mustafasahin0/BasicTimer/releases/latest/download/BasicTimer-1.5.0-universal.dmg"><strong>Download DMG (Universal · Apple Silicon &amp; Intel)</strong></a>
  &nbsp;·&nbsp;
  <a href="https://mustafasahin0.github.io/BasicTimer/"><strong>Live Website &amp; Interactive Demo</strong></a>
  &nbsp;·&nbsp;
  <a href="https://mustafasahin0.github.io/BasicTimer/llms.txt"><strong>llms.txt</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/mustafasahin0/BasicTimer/actions/workflows/ci.yml"><img src="https://github.com/mustafasahin0/BasicTimer/actions/workflows/ci.yml/badge.svg" alt="CI" valign="middle" /></a>
</p>

<p align="center">
  <img src="docs/preview.png" width="760" alt="BasicTimer macOS menu bar popover, countdown progress hairline, and red 00:00 finish alert preview" />
</p>

---

## Why BasicTimer?

Most macOS menu bar timers pull in Electron, SwiftUI, `NSTextView`/TextKit, or poll at 1–60 Hz. **BasicTimer** is a single-file native Objective-C Mac countdown timer engineered to sit right at the native macOS floor—ideal if you want a distraction-free Pomodoro (`25m`), deep-work (`50m`), or quick countdown timer with zero telemetry, zero subscriptions, and near-zero battery impact:

| Metric | BasicTimer | Typical Native / Electron Timer |
| :--- | :---: | :---: |
| **Physical Memory (`footprint`)** | **13 MB** (`~0.1%` RAM) | 30 – 250+ MB |
| **CPU (Idle & > 1 min left)** | **0.0%** | 0.2% – 3.0% |
| **Universal Binary Size** | **220 KB** (`arm64` + `x86_64`) | 5 – 150 MB |
| **Third-Party Dependencies** | **0** | Many |
| **Dock Icon / Background Daemons** | **None** (`LSUIElement`) | Often present |

### How It Stays Ultra-Light
- **Direct `CALayer` Glyph-Atlas Renderer**: Pre-renders digits once into a ~46 KB Retina sprite sheet and updates only changed `CALayer.contentsRect` slots—bypassing AppKit Auto Layout, `FBSScene` IPC, and per-second `NSStatusBarButtonCell` CoreText redraws.
- **Adaptive One-Shot Wakeups**: Uses a single monotonic `dispatch_source_t` firing **once per minute** while > 1 minute remains (`25m`, `1h30m`), automatically switching to **1-second ticks** (`01:00` → `00:01`) for the final minute, and cancelling completely at `00:00` or when paused.
- **Ephemeral Zero-TextKit Popover**: No `NSMenu`, no `NSTextField`, no TextKit/Spellcheck/ICU/SwiftUI overhead. The input pill is drawn with pure CoreGraphics and **deallocated immediately** on close, followed by `malloc_zone_pressure_relief`.

---

## Features

- **Menu bar only (`LSUIElement`)**: Click `00:00` in your macOS menu bar, enter a duration, press **Enter**. No Dock icon, no settings window, no background daemons.
- **Flexible time formats, live preview & paste**: `5` (5 min), `0.5` (30 sec), `45s`, `1h30` / `1h30m`, `1m30` / `1m30s`, `1:30`, `1:05:00`, `@14:30` / `@2:30pm` (count down to a clock time), plus `+5` / `-5` to extend or trim a running timer. Shows a live parsed preview in the footer while typing (including today vs tomorrow on `@` targets) and supports `⌘V` paste & `⌘⌫` clear.
- **Customizable 1-click presets & contextual hover hints**: Defaults to `5m` · `15m` · `25m` · `50m` (Pomodoro & 50/10 deep work). Two-finger click, `⌥`-click, or `⌃`-click any pill to edit its duration inline (`↺` secondary-click restores defaults), with contextual footer hints on hover — saved via macOS `NSUserDefaults` with no settings window.
- **1.5px menubar progress hairline**: Subtle, Light/Dark-adaptive progress bar tucked beneath the menubar digits that updates only on existing wakeups (`0.0%` extra CPU) and hides when idle or finished.
- **Live `MM:SS` peek & seamless restart resume**: Click the menubar during minute mode (`24m`) to watch the exact countdown (`24:17 left`) tick live while the popover is open; running or paused timers resume seamlessly across app restarts, reboots, and Homebrew upgrades. Launching via Spotlight or Applications while already running pops the input pill open.
- **Sleep- & clock-jump-aware**: Uses `CLOCK_MONOTONIC_RAW`, `NSWorkspaceDidWakeNotification`, and `NSSystemClockDidChangeNotification`, so closing your MacBook lid or NTP/DST changes never drift or freeze the countdown.
- **Pause / Resume**: Press `Space`, click the inline `⏸`/`▶` button, or **Right-click / `⌥`-click / `⌃`-click** the menubar timer (snaps the progress bar, dims digits, and drops CPU to `0.0%`).
- **Finish alert (click to dismiss)**: At `00:00`, turns into a crisp Apple `systemRed` pill with 5 smooth GPU-composited pulses (respects macOS Reduce Motion), then stays solid red. Left-clicking the menubar during or after the pulse clears the red alert and opens the popover (Right/`⌥`/`⌃`-click dismisses quietly without opening it).
- **`basictimer://` URL automation**: Trigger timers from Apple Shortcuts, Raycast, Alfred, Stream Deck, or Terminal (`open "basictimer://25m"`, `basictimer://@14:30`, `basictimer://+5`, `basictimer://pause`, `basictimer://resume`, `basictimer://toggle`, `basictimer://reset`, `basictimer://open`) with zero background daemons.
- **Native Launch at Login (`SMAppService`)**: Dedicated one-click **Launch at Login** toggle switch inside the popover (or press `L` with an empty input field) using Apple's native macOS 13+ Login Items API—queried lazily only when the popover opens (`0.0%` extra CPU, no background daemons, and opens **System Settings → Login Items** automatically if approval is needed).
- **Keyboard shortcuts**: `Enter` start · `Space` pause/resume · `L` Launch at Login · `⌘V` paste · `⌘⌫` clear · `r` / `⌘R` reset · `q` / `⌘Q` quit · `Esc` close.
- **Zero-overhead update check**: Runs a single out-of-process `/usr/bin/curl` strict-HTTPS `HEAD` check (no `CFNetwork`/`NSURLSession` loaded in RAM) once after launch and on-demand from the popover footer (`v1.5.0 · Check updates`), opening GitHub Releases in your browser when a newer version is available.

---

## Installation

### Option 1: Homebrew (Recommended for easy updates)
```bash
brew install --cask mustafasahin0/tap/basictimer
```
Update anytime with:
```bash
brew upgrade --cask basictimer
```

### Option 2: Download Release DMG
1. Download [`BasicTimer-1.5.0-universal.dmg`](https://github.com/mustafasahin0/BasicTimer/releases/latest/download/BasicTimer-1.5.0-universal.dmg) from [Releases](https://github.com/mustafasahin0/BasicTimer/releases/latest).
2. Open the DMG and drag **BasicTimer** into **Applications**.

> **First launch (unsigned open-source build):** Because this free project is ad-hoc signed rather than notarized with a paid Apple Developer account, macOS will ask you to approve it on first launch. Open **System Settings → Privacy & Security** and click **Open Anyway** (or right-click `BasicTimer.app` → **Open**).

### Option 3: Build from Source (macOS 13+, Xcode Command Line Tools)
```bash
git clone https://github.com/mustafasahin0/BasicTimer.git
cd BasicTimer
make install
open /Applications/BasicTimer.app
```

Other Make targets:
- `make` — build native architecture `BasicTimer.app`
- `make universal` — build Universal Binary (`arm64` + `x86_64`) `BasicTimer.app`
- `make test` — run pure-C unit tests (parser, overflow bounds, formatter, presets, update check)
- `make icon` — regenerate `Resources/AppIcon.icns` & `docs/icon.png` from `scripts/make_icon.m`
- `make dmg` — build `dist/BasicTimer-1.5.0-universal.dmg`
- `make clean` — remove build artifacts

---

## License

MIT — see [LICENSE](LICENSE).
