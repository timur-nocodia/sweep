# Sweep

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-black)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange)](https://www.swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Latest release](https://img.shields.io/github/v/release/timur-nocodia/sweep?display_name=tag)](https://github.com/timur-nocodia/sweep/releases/latest)

A local macOS cleaner built around **transparent rules**. Sweep shows what will be
removed, why it is considered junk, and what the risk is before anything happens.
Cleanup goes to the Trash, is written to a journal, and can be undone.

No root helper. No background daemon. No network access. No telemetry.
Rules are plain JSON files.

> **Status:** 0.1.0, early public build. Review the scan results before cleaning.
> This is a cleaner: use it at your own risk and keep backups of important data.

## Download

Grab the latest build from **[GitHub Releases](https://github.com/timur-nocodia/sweep/releases/latest)**.

- Requires **macOS 26 or later**.
- The app is **ad-hoc signed and not notarized by Apple**, so macOS will show a
  Gatekeeper warning on first launch.
- Open it with **right-click → Open**, or use **System Settings → Privacy &
  Security → Open Anyway**.
- Only bypass Gatekeeper for a build you trust.

## Screenshots

![Sweep overview](Screenshots/overview.png)

| Developer caches | Disk & Dev |
|---|---|
| ![Developer caches](Screenshots/developer-caches.png) | ![Disk and Dev](Screenshots/disk-dev.png) |

## Features

- **Cleanup**: user caches and logs, application support caches, Xcode data,
  iOS backups, Mail attachments, Photos caches, developer caches (Node, Rust,
  JVM, Go, .NET, Dart, editors), and Trash.
- **Large and old files**, old downloads, with explicit selection and confirmation.
- **Uninstaller**: `.app` bundles plus leftovers found by `CFBundleIdentifier`.
- **Privacy**: history and cookies for Safari, Chrome, and Firefox. Permanent
  only, and blocked while the browser is running.
- **Disk**: a storage browser with folder sizes, drill-down, Quick Look,
  Show in Finder, and file cleanup to the Trash with undo.
- **Dev**: Docker/Podman `system prune --force` with target verification,
  `~/Library/Containers` caches, and git worktrees with merged/stale/dirty/
  detached status.
- **Developer caches** for common toolchains and editors.
- English and Russian UI localization.

The bundled catalog currently contains **18 rules**. User rules can be added as
JSON files under `~/Library/Application Support/Sweep/Rules/`.

## Safety model

- Every path is checked twice: while planning and immediately before removal.
- A `(device, inode, mode)` identity check protects against a file being
  swapped between scan and cleanup.
- Symlinks, app bundles, immutable files, and files newer than five minutes are
  left alone.
- The journal is stored at `~/Library/Application Support/Sweep/Journal/journal.jsonl`.
- Rules cannot overlap or be nested inside one another; the catalog is
  validated on load.
- System paths, root helpers, and background agents are intentionally out of scope.

## Build from source

Requirements: macOS 26+, Xcode 26 / Swift 6.

```bash
swift build
swift test
swift run sweepctl rules
swift run sweepctl scan
swift run sweepctl clean --dry-run
```

Build the app bundle:

```bash
./Scripts/make-app.sh
open Sweep.app
```

`make-app.sh` uses a local self-signed identity if one was created with
`./Scripts/setup-signing.sh`; otherwise it falls back to ad-hoc signing. The
local identity exists only to keep TCC permissions stable across rebuilds.

Build a DMG:

```bash
./Scripts/make-app.sh
./Scripts/make-dmg.sh
# dist/Sweep-<version>.dmg and dist/SHA256SUMS.txt
```

The DMG contains an ad-hoc signed app and is not notarized. For warning-free
distribution you need an Apple Developer ID certificate and notarization.

## CLI

`sweepctl` exposes the same rule engine without the UI:

```bash
swift run sweepctl rules
swift run sweepctl scan
swift run sweepctl scan --rule user-caches
swift run sweepctl clean --rule user-caches --dry-run
```

## Project layout

- `Sources/SweepCore` — rules, path policy, scanning, planning, journal, cleanup, undo.
- `Sources/SweepUI` — SwiftUI app and view models.
- `Sources/sweepctl` — command-line interface.
- `Tests/SweepCoreTests` and `Tests/SweepUITests` — unit and model tests.
- `Scripts/` — app/DMG packaging and local signing helpers.
- `Screenshots/` — product screenshots used in this README.

## Contributing

Please read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.
For security issues, use the private reporting flow in [SECURITY.md](SECURITY.md).
All participants are expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
Release history is in [CHANGELOG.md](CHANGELOG.md).

## License

Sweep is released under the [MIT License](LICENSE).

Sweep is an independent project and is not affiliated with Apple.
