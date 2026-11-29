# ACP for Foundation Models

An [Agent Client Protocol](https://agentclientprotocol.com) agent for [Zed](https://zed.dev)'s agent panel, backed by Apple's Foundation Model, on Private Cloud Compute or on-device.

- Ask about your code, and have the agent read, search, and edit your project. Edits show as diffs and apply only when you accept them.
- Let the agent run shell commands such as `git status` or your tests. Zed runs each one in its terminal after you approve it.
- Pick the model per thread: **PCC** (Private Cloud Compute, with Light or Deep reasoning) or **System** (on-device).
- Threads pick up where you left off after you restart Zed.

Requires macOS 27 or later on Apple silicon, with Apple Intelligence turned on.

## Install

1. Install **ACP for Foundation Models** from [TestFlight](https://testflight.apple.com/join/6WTmvPTU).
2. Open Foundation Models ACP once. Under Folder Access, add the folder that holds your projects (for example `~/Developer`), so the agent can list and search them.
3. In Zed, add the agent: from the ACP Registry once it's listed there, or by hand with the settings the app's window shows under Zed › Set Up by Hand.
4. Quit and reopen Zed, then start a new Foundation Models thread.

## Install a development build

```sh
scripts/package.sh            # builds Foundation Models ACP.app and writes dist/fm-acp-darwin-aarch64.zip
scripts/package-launcher.sh   # builds fm-acp-launcher and writes dist/fm-acp-launcher-darwin-aarch64.zip
scripts/install.sh            # installs both and prints the Zed settings
```

Then add the agent to Zed's `settings.json`, using the absolute path `install.sh` prints:

```json
"agent_servers": {
  "Foundation Models": {
    "type": "custom",
    "command": "/Users/you/.local/bin/fm-acp-launcher",
    "args": [],
    "env": {}
  }
}
```

The launcher is what the ACP Registry installs: it starts the app's agent if Foundation Models ACP is installed, and otherwise asks you to install it with TestFlight.

Zed keeps one agent process running across threads, so quit and reopen Zed after installing a new build.

## Privacy

On PCC, conversations are sent to Apple's Private Cloud Compute; on System, they stay on your Mac. So that threads survive a Zed restart, each conversation (including any file contents the agent read) is also saved inside the app's sandbox container on your Mac, and deleted 30 days after it was last used. The developer collects no data.

## Not supported yet

Images in prompts, `session/list`, `.gitignore`-aware search, and ACP v2.

## Develop

- `swift test` runs the protocol and tool tests; `xcrun swift format lint --strict --recursive Sources Tests App Launcher Package.swift` checks formatting (`xcrun swift format format -i -r …` fixes it). CI runs both on every pull request.
- `App/ACP for Foundation Models.xcodeproj` builds and signs the app (scheme "Foundation Models ACP") and the launcher (scheme "fm-acp-launcher"). To build it yourself, set your own development team and bundle IDs; the PCC entitlement is managed by Apple and has to be granted to your team.
- [AGENTS.md](AGENTS.md) covers the layout, the rules, and diagnostics. [docs/adr](docs/adr) records the design decisions.

## Release

Releases are automated with [release-please](https://github.com/googleapis/release-please) and GitHub Actions:

1. Merge pull requests into `main` with [Conventional Commits](https://www.conventionalcommits.org) titles (`feat: …`, `fix: …`); squash merging makes the title the commit message.
2. release-please keeps a release PR open with the next version and changelog. Merging it tags `vX.Y.Z` and creates the GitHub Release.
3. The same workflow then signs the launcher with Developer ID, notarizes it, and attaches the zip and the filled-in `agent.json` to the release. It also archives the app at that version and uploads it to TestFlight.
4. The first time only, open a PR to the [ACP Registry](https://github.com/agentclientprotocol/registry) with `registry/fm-acp/`, using the `agent.json` attached to the release. After that, the registry picks up new GitHub Releases on its own.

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

## License

[MIT](LICENSE)
