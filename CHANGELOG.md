# Changelog

All notable changes to **BasicTimer** are documented in this file.

## [1.5.0] - 2026-12-20

### Added & Improved
- **Native Launch at Login (`SMAppService`)**: Added a dedicated full-width **Launch at Login** toggle row with a native-style pill switch inside the popover (and `L` keyboard shortcut when the input field is empty), matching QuietBar and ClipBar. Includes explicit `SMAppServiceStatusRequiresApproval` handling (`Approve ↗` opens **System Settings → Login Items**) and dimmed fallback when run outside a `.app` bundle.
- **Zero-overhead lazy Login Item checks**: Queries `SMAppService` strictly on popover open and toggle (never at startup or on timer ticks), keeping `0.0%` idle CPU and `~13 MB` physical memory footprint intact.
- **Tests, guardrails & preview**: Added Launch at Login unit tests (`tests/test_basictimer.m`), updated the `otool -L` zero-bloat CI guardrail to the 9 core macOS libraries (`+ServiceManagement`), and refreshed `docs/preview.png` and the interactive web demo in `docs/index.html`.

**Assets**: `BasicTimer-1.5.0-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.4.0] - 2026-12-19

### Added & Improved
- **Click-to-dismiss red finish alert**: At `00:00`, plays 5 smooth GPU-composited pulses (respecting macOS Reduce Motion) and stays solid red until dismissed; left-click clears the alert and opens the popover, while Right/`⌥`/`⌃`-click dismisses quietly.
- **Live input preview & clipboard paste**: Shows a live parsed preview in the popover footer while typing (including today vs tomorrow for `@` clock targets) and adds `⌘V` paste and `⌘⌫` clear.
- **`basictimer://` URL automation**: Trigger timers from Apple Shortcuts, Raycast, Alfred, Stream Deck, or Terminal (`basictimer://25m`, `@14:30`, `+5`, `pause`, `resume`, `toggle`, `reset`, `open`) with zero background daemons.
- **Reliability & test fixes**: Expanded pure-C unit tests and tightened CI/release guardrails.

**Assets**: `BasicTimer-1.4.0-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.3.0] - 2026-12-19

### Added & Improved
- **Target clock times & shorthands**: Count down to a specific time of day using `@14:30` or `@2:30pm`, plus compact duration shorthands (`1h30`, `1m30`).
- **Contextual hover hints**: Displays helpful hints in the popover footer when hovering preset pills and controls.
- **Seamless restart persistence**: Running and paused timers persist across app restarts, Mac reboots, and Homebrew upgrades.
- **Automated CI releases**: Added GitHub Actions release workflow with `Info.plist` version verification, universal binary size (`≤ 300 KB`) and `otool -L` zero-bloat guardrails, and `SHA256SUMS.txt` publishing.

**Assets**: `BasicTimer-1.3.0-universal.dmg` (macOS 13+ Universal, 1.6 MB) · `SHA256SUMS.txt`

## [1.2.0] - 2026-12-19

### Added & Improved
- **Customizable inline presets**: Two-finger click, `⌥`-click, or `⌃`-click any preset pill (`5m`, `15m`, `25m`, `50m`) to edit its duration inline (`↺` secondary-click restores defaults), saved in `NSUserDefaults`.
- **1.5px menubar progress hairline**: Light/Dark-adaptive progress bar tucked beneath the menubar digits that updates only on existing wakeups (`0.0%` extra CPU).
- **Menubar re-click fix & CI**: Fixed re-clicking the menubar icon while the popover is open, added pure-C unit test suite (`tests/test_basictimer.m`), and added GitHub Actions CI.

**Assets**: `BasicTimer-1.2.0-universal.dmg` (macOS 13+ Universal, 1.6 MB)

## [1.1.0] - 2026-12-19

### Added & Improved
- **Sleep- & clock-jump-aware countdown**: Uses `CLOCK_MONOTONIC_RAW`, `NSWorkspaceDidWakeNotification`, and `NSSystemClockDidChangeNotification` so lid sleep and NTP/DST jumps never drift or freeze the timer.
- **Compound & relative time syntax**: Supports compound durations (`1h30m`, `1m30s`) and relative adjustments (`+5`, `-5`) to extend or trim a running timer.
- **Live `MM:SS` popover peek & floor-minute display**: Displays clean minute counts in the menubar while > 1 min remains and shows exact live `MM:SS` ticks while the popover is open.
- **Homebrew tap docs**: Added `brew install --cask mustafasahin0/tap/basictimer` instructions.

**Assets**: `BasicTimer-1.1.0-universal.dmg` (macOS 13+ Universal, 1.6 MB)

## [1.0.1] - 2026-12-19

### Added & Improved
- **Zero-overhead update checker**: Checks GitHub Releases via a single out-of-process `/usr/bin/curl` strict-HTTPS `HEAD` redirect (zero `CFNetwork`/`NSURLSession` loaded into RAM).
- **Popover version footer**: Displays the installed version and one-click **Check updates** action directly inside the popover footer.

**Assets**: `BasicTimer-1.0.1-universal.dmg` (macOS 13+ Universal, 1.6 MB)

## [1.0.0] - 2026-12-19

### Initial Release
- **Pure Objective-C macOS menu bar countdown & Pomodoro timer (`LSUIElement`)**: Direct `CALayer` glyph-atlas renderer, adaptive one-shot `dispatch_source_t` wakeups (1/min > 1 min remaining, 1/sec in final minute, 0 when idle), ephemeral CoreGraphics popover (no TextKit/SwiftUI/Electron), `~13 MB` physical footprint, `0.0%` idle CPU, and `0` third-party dependencies.

**Assets**: `BasicTimer-1.0.0-universal.dmg` (macOS 13+ Universal, 1.6 MB)
