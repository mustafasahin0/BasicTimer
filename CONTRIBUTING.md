# Contributing to BasicTimer

Thanks for your interest in contributing to **BasicTimer**!

## Design Philosophy

BasicTimer is a single-file Pure Objective-C + C macOS menu bar countdown timer built to sit right at the native macOS floor:

- **Zero bloat**: No Swift, SwiftUI, Electron, TextKit (`NSTextField`/`NSTextView`), `NSMenu`, `CFNetwork`, `NSSound`, or third-party dependencies.
- **Strict guardrails**: Universal binary (`arm64` + `x86_64`) ≤ 300 KB, strictly 9 allowed macOS system libraries (`otool -L`), `~13 MB` physical footprint, and `0.0%` CPU when idle or > 1 minute remaining.

Before writing code, please read [AGENTS.md](AGENTS.md) for the complete architecture invariants and CI checks.

---

## Before Opening a Pull Request

- For bug fixes and small refinements, feel free to open a PR directly.
- For new features or UI changes, please open an issue first to make sure they fit BasicTimer's ultra-minimal scope.
- If a change affects user-facing behavior or shortcuts, keep `README.md` and the interactive web demo in `docs/index.html` in sync.

---

## Local Development & Verification

Prerequisites: macOS 13+ with Xcode Command Line Tools (`clang`).

Run the exact CI checks locally before submitting a PR:

```bash
# Run pure-C unit tests (parser, bounds, formatter, presets, update check)
make test

# Strict universal build (-Werror + LTO)
make universal CFLAGS="-Os -flto -fvisibility=hidden -Wall -Wextra -Werror -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=13.0"

# Verify signature, <= 300 KB size, and 9-library otool -L guardrail
codesign --verify --deep --strict BasicTimer.app
stat -f%z BasicTimer.app/Contents/MacOS/BasicTimer
otool -L BasicTimer.app/Contents/MacOS/BasicTimer
```

---

## Reporting Bugs & Security Issues

- **Bugs**: Open a GitHub Issue with your macOS version, architecture (Apple Silicon / Intel), BasicTimer version, and clear reproduction steps.
- **Security vulnerabilities**: Please report privately via [SECURITY.md](SECURITY.md) instead of opening a public issue.
