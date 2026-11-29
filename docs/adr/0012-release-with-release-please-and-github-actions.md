# 12. Release with release-please and GitHub Actions

Date: 2026-11-28

## Status

Accepted

Amended by [14. Publish the registry entry with the release](0014-publish-the-registry-entry-with-the-release.md)

## Context

A release has several steps: sign and notarize the launcher, attach it to a GitHub Release, keep `agent.json` in step with it, and upload the app to TestFlight. Done by hand, these steps drift apart.

## Decision

- Use Conventional Commits. release-please keeps a release PR with the next version and changelog. Merging it tags `vX.Y.Z` and creates the GitHub Release.
- In the same workflow:
  - Sign the launcher with Developer ID, notarize it, attach it and the filled-in `agent.json` to the release, and commit `agent.json` back to `main`.
  - Archive the app and upload it to TestFlight.
- Pass the version to builds as `MARKETING_VERSION`. Use the build time (`yyyyMMddHHmm`) as `CURRENT_PROJECT_VERSION`, so build numbers only go up.
- Lint with the toolchain's `swift format` (`.swift-format`), and test with `swift test` and unsigned Xcode builds, on every pull request. Validate the registry entry with the registry's own build script. Use the `xcode-27` runner.
- Pin actions to commit SHAs.

## Consequences

- Signing identities, the Mac App Store profile, and an App Store Connect API key live in repository secrets.
- `release-as` in `release-please-config.json` makes the first release 0.1.0. It sets the version only: release-please still waits for a user-facing commit (`feat:` or `fix:`) before it opens a release PR. Remove it after that release, or release-please will keep proposing 0.1.0.
- After the first registry PR, the registry updates itself from GitHub Releases.
