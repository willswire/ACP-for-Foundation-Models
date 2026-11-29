# 14. Publish the registry entry with the release

Date: 2026-11-28

## Status

Accepted

Amends [12. Release with release-please and GitHub Actions](0012-release-with-release-please-and-github-actions.md)

## Context

The 0.1.0 release showed two problems with ADR 12:

- The release job couldn't commit the filled-in `agent.json` back to `main`. `main` only takes signed commits, through pull requests.
- Keychain Access gives every exported `.p12` the same `localKeyID`. Identities merged into one `.p12` collapse into one when it's imported, so CI was missing signing identities.

## Decision

- Attach the filled-in `agent.json` to the GitHub Release and don't commit it back. The copy in `registry/fm-acp/` is a template. The first registry PR uses the release's copy, and later versions come from GitHub Releases.
- Keep each signing identity in its own `.p12` and its own secret: `DEVELOPER_ID_P12_BASE64` for the launcher job, and `DISTRIBUTION_P12_BASE64` and `INSTALLER_P12_BASE64` for the TestFlight job, all with the same password. Each job gets only the identities it signs with.
- Drop `release-as`, now that 0.1.0 exists.

## Consequences

- The release workflow no longer writes to `main`, so its checkouts keep no credentials.
- `registry/fm-acp/agent.json` on `main` keeps a placeholder version and checksum.
