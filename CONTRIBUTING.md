# Contributing to Sweep

Thanks for your interest. Sweep is a small macOS project with a strong safety
model; please keep changes focused and easy to review.

## Before you start

- Open an issue for a bug or a feature before sending a large PR.
- For security issues, do **not** open a public issue. See [SECURITY.md](SECURITY.md).
- Do not add telemetry, network access, a root helper, or a background daemon.

## Development

Requirements: macOS 26+, Xcode 26, Swift 6.

```bash
swift build
swift test
./Scripts/make-app.sh
open Sweep.app
```

`swift test` should stay green. Add a focused test for every behavior change.
The test suite uses temporary home directories; never point tests at a real
user's home or real caches.

## Safety invariants

Cleanup code must preserve the existing guarantees:

- paths are validated while planning and again immediately before removal;
- `(device, inode, mode)` identity is checked before every cleanup;
- symlinks, app bundles, immutable files, and fresh files are not removed;
- deletions go to the Trash with a journal entry and undo support unless the
  rule is explicitly permanent and the user confirms it;
- shell commands, if any, use fixed arguments and no user-controlled
  interpolation.

If a change weakens one of these invariants, explain why in the PR and add
tests for the failure modes.

## Rules

Built-in rules live in `Sources/SweepCore/Resources/Rules/v1/`. A rule must
stay inside the allowlist, have a stable ID, and include a human-readable
title, risk, and deletion mode. Test new rules against a temporary fixture.

User rules are JSON files in `~/Library/Application Support/Sweep/Rules/`.

## Style

- Swift 6, SwiftUI + Observation, no third-party dependencies unless discussed.
- Keep user-facing strings in `Localization/Localizable.xcstrings` (English and
  Russian), then run `./Scripts/compile-strings.sh` and commit the generated
  `en.lproj` / `ru.lproj` files. SwiftPM copies the compiled `.lproj` resources;
  the catalog itself is not bundled.
  SwiftPM compiles the catalog into the resource bundle.
- Use native macOS controls and respect Reduce Motion / VoiceOver.
- Prefer small, named types over large view bodies.
- Do not reformat unrelated code or mix refactors with behavior changes.

## Pull requests

Include:

- what changed and why;
- the user-visible impact and any safety trade-offs;
- tests run;
- screenshots for UI changes (no personal paths or real scan data).

By contributing you agree that your contribution is licensed under the MIT
License in [LICENSE](LICENSE).
