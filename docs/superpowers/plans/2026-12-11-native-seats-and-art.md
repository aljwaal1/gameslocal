# Native Seats and Art Implementation Plan

> For agentic workers: execute one regression at a time.

**Goal:** Keep public game art and player identification consistent with the Android host.
**Architecture:** Host projects resolved public table colors. Both plane renderers use identical hull paths and stable network seat colors. Browser tests replay permitted per-seat views.
**Tech Stack:** Flutter, Dart, Canvas 2D, Playwright.
**Spec:** ../specs/2026-12-11-native-seats-and-art-design.md

- [ ] Reproduce mismatched table colors in Safari and wrong plane identity at the host's coordinates.
- [ ] Project and validate visual-only palettes and checkers capture cues; never expose hands.
- [ ] Share the aircraft vectors and palette; keep peer colors and label each player's view.
- [ ] Run new browser regressions, existing 13 routes, Flutter suites and build an independent APK.
