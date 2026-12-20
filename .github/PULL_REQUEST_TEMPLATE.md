## Summary

<!-- Briefly describe what this PR changes and why. -->

## Testing

<!-- Describe the tests and manual verification you ran. -->

## Checklist

- [ ] Preserves single-file Pure Objective-C + C architecture (no Swift, SwiftUI, TextKit, `NSMenu`, `CFNetwork`, `NSSound`, or third-party dependencies)
- [ ] `make test` passes
- [ ] Strict `make universal` build passes (`-Werror`, `≤ 300 KB`, 8 allowed `otool -L` libraries)
- [ ] Documentation (`README.md`, `docs/index.html`, `CHANGELOG.md`) updated if user-facing behavior changed
