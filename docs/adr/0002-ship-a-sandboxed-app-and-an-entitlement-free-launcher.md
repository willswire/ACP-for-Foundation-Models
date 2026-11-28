# 2. Ship a sandboxed app and an entitlement-free launcher

Date: 2026-11-28

## Status

Accepted

## Context

Zed installs agents from the ACP Registry as plain binaries in a zip. Private Cloud Compute needs the managed `com.apple.developer.private-cloud-compute` entitlement, which only an app distributed through App Store Connect can carry, and that app must be sandboxed.

## Decision

Ship two pieces:

- **Foundation Models ACP.app**, distributed through TestFlight: the whole agent, sandboxed, with the PCC entitlement. Its executable `fm-acp` speaks ACP on stdio when run with `--acp`. Opened normally, it shows a setup window.
- **`fm-acp-launcher`**, distributed through the ACP Registry: a Developer ID–signed, notarized command-line tool with no entitlements and no Foundation Models code. It finds the app by bundle ID and `execv`s `fm-acp --acp`, so Zed's pipes pass straight through. If the app is missing, it answers ACP itself: `auth_required`, and an auth method that opens the TestFlight page.

The only contract between them is "`fm-acp --acp` speaks ACP on stdio", so they version independently.

## Consequences

- Every model request comes from the app, so the entitlement stays where Apple's rules require it.
- Users install two things. The launcher's in-Zed prompt makes the second one discoverable.
- Zed keeps one agent process, so after installing the app, users must restart Zed.
