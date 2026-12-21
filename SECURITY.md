# Security Policy

## Supported Versions

Security fixes are released on the latest `1.x` version of BasicTimer:

| Version | Supported |
| :--- | :---: |
| `1.5.x` (latest) | Yes |
| `< 1.5.0` | Upgrade to latest |

---

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

Instead, submit a private report through GitHub Security Advisories:

- **Private report**: https://github.com/mustafasahin0/BasicTimer/security/advisories/new

Please include:
- A clear description of the vulnerability and its potential impact.
- Your macOS version, architecture (Apple Silicon / Intel), and BasicTimer version.
- Minimal reproduction steps (for example, a crafted `basictimer://` URL or input string).

You can expect an initial acknowledgment within **7 days** (best-effort for an open-source solo project), followed by a coordinated fix before public disclosure.

---

## Attack Surface & Protections

BasicTimer is a single-file, offline macOS menu bar utility with zero third-party dependencies, zero listening network sockets, and zero telemetry:

- **`basictimer://` URL scheme & input parsing**: All user and URL inputs are validated by a hardened pure-C parser with strict overflow checks and duration bounds (`[1s, 99h59m59s]`), covered by unit tests in `tests/test_basictimer.m`.
- **Update checks**: Runs an out-of-process `/usr/bin/curl --proto =https --max-redirs 0 -sI` check against `https://github.com/mustafasahin0/BasicTimer/releases/latest` (never loads `CFNetwork` into RAM and never auto-downloads or executes remote binaries).

---

## Verifying Release Integrity

Every GitHub Release publishes a `SHA256SUMS.txt` alongside the universal DMG. Verify downloads locally before installing:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

---

## Out of Scope

- **macOS Gatekeeper prompts**: Open-source builds are ad-hoc signed rather than notarized with a paid Apple Developer ID; macOS prompting for one-time *Open Anyway* approval is expected.
- **Same-user local preferences**: Preset and timer state stored in standard macOS `NSUserDefaults` relies on OS-level user isolation.
