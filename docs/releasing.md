# Releasing

Releases are automated with [release-please](https://github.com/googleapis/release-please) and GitHub Actions ([ADR 12](adr/0012-release-with-release-please-and-github-actions.md), amended by [ADR 14](adr/0014-publish-the-registry-entry-with-the-release.md)):

1. Merge pull requests into `main` with [Conventional Commits](https://www.conventionalcommits.org) titles (`feat: …`, `fix: …`); squash merging makes the title the commit message.
2. release-please keeps a release PR open with the next version and changelog. Merging it tags `vX.Y.Z` and creates the GitHub Release.
3. The same workflow then signs the launcher with Developer ID, notarizes it, and attaches the zip and the filled-in `agent.json` to the release. It also archives the app at that version and uploads it to TestFlight.
4. The first time only, open a PR to the [ACP Registry](https://github.com/agentclientprotocol/registry) with `registry/fm-acp/`, using the `agent.json` attached to the release. After that, the registry picks up new GitHub Releases on its own.

## Secrets

The release workflow needs these repository secrets:

| Secret | What it holds |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | The Developer ID Application identity (launcher), as a base64 `.p12` |
| `DISTRIBUTION_P12_BASE64` | The Apple Distribution identity (app), as a base64 `.p12` |
| `INSTALLER_P12_BASE64` | The Mac Installer Distribution identity (app upload; Keychain Access names it "3rd Party Mac Developer Installer"), as a base64 `.p12` |
| `P12_PASSWORD` | The password of all three `.p12` files |
| `MAC_APP_STORE_PROFILE_BASE64` | The Mac App Store provisioning profile for `com.willswire.fm-acp` (with the Private Cloud Compute entitlement), base64-encoded |
| `APP_STORE_CONNECT_KEY_BASE64` | An App Store Connect API key (`.p8`, App Manager or Admin role), used to notarize the launcher and upload the app, base64-encoded |
| `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER` | That key's ID and issuer ID |
