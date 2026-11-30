# Security Policy

## Supported versions

Security fixes are provided for the latest release on the `main` branch.

## Reporting a vulnerability

Please **do not** open a public GitHub issue for a vulnerability.

Use GitHub's private vulnerability reporting:
**Security → Report a vulnerability** on this repository.

Include:

- affected version and macOS version;
- a minimal reproduction or proof of concept;
- impact assessment;
- any suggested fix.

You will get an acknowledgement as soon as possible. Please allow time for a
fix and a coordinated disclosure before publishing details.

## Scope

Sweep is a local cleaner. The most relevant security areas are:

- path traversal or symlink escapes in cleanup rules;
- unsafe shell command execution;
- writing outside the app's Application Support directory;
- bypassing the path policy or deletion guard;
- leaking local paths, credentials, or scan results.

Out of scope: issues that require disabling Gatekeeper globally, modifying the
app bundle, or running untrusted user rules.
