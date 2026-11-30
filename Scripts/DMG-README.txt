Sweep 0.1.0
===========

INSTALL
1. Drag Sweep.app into the Applications folder.
2. Launch Sweep from Applications.

FIRST LAUNCH
This build is ad-hoc signed and NOT notarized by Apple. macOS will warn that
the developer cannot be verified. This is expected. To open it:
  - right-click Sweep → Open → Open;
  - or System Settings → Privacy & Security → Open Anyway.
If macOS says the app is damaged, remove the quarantine flag only if you
trust the source:
  xattr -dr com.apple.quarantine /Applications/Sweep.app

PERMISSIONS
Sweep runs without root and without a background daemon. On first launch it
will ask for folder access and, when needed, Full Disk Access. Grant only the
permissions you actually need.

WHAT IS INSIDE
- caches, logs, Xcode data, iOS backups, Mail, Photos, and developer caches;
- Disk: folder sizes, Quick Look, Show in Finder, and file cleanup to Trash
  with undo;
- Dev: Docker/Podman prune, container caches, and git worktrees with status;
- everything runs locally, without network access or telemetry.

Only bypass Gatekeeper when you trust the source of this DMG. Do not disable
Gatekeeper globally.

Sweep 0.1.0 · macOS 26+
