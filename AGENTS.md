# Foundation Models ACP

Foundation Models ACP (binary `fm-acp`) is an [Agent Client Protocol](https://agentclientprotocol.com) (ACP v1) adapter for Apple's Foundation Models, on Private Cloud Compute or on-device (`pcc` / `system`, picked per session by the client). Any ACP client can use it; Zed is the one it's built and tested with, so the rest of this file names Zed where a client is meant. Zed launches `Foundation Models ACP.app/Contents/MacOS/fm-acp` as a subprocess and speaks newline-delimited JSON-RPC over stdio; the agent turns each prompt into a `LanguageModelSession` turn with a small set of tools. Design decisions are recorded as ADRs in [docs/adr](docs/adr): read the relevant ones before changing anything, and when a decision changes, add a new ADR (format of `0001`) that supersedes the old one.

## Layout

- `Package.swift`, `Sources/ACPWire`: JSON-RPC framing, ACP v1 types, request routing (pure Foundation).
- `Sources/FMAgent`: ACP session ↔ `LanguageModelSession` (`AgentModel`: PCC or on-device; `SessionConfig`: the model and reasoning pickers), instructions, tools. The only module importing FoundationModels. Also the two things the app's window uses: `ModelStatus` (both models' availability and the PCC quota, worded for the user) and `FolderGrants` (security-scoped bookmarks the window writes and the agent reads). `SessionHistory` (wraps the client, recording what Zed showed) and `SessionStore` (saves that plus the transcript after every turn) let `session/load` and `session/resume` restore a thread in a new process.
- `Tests/ACPWireTests`: Swift Testing; `Fixtures/*.jsonl` are recorded transcripts replayed by `TranscriptTests`.
- `Tests/FMAgentTests`: deterministic plumbing only (path confinement, output caps, edit matching, session storage and history) — never model output.
- `App/ACP for Foundation Models.xcodeproj`: the "Foundation Models ACP" app target (scheme "Foundation Models ACP") that wraps the executable, signs it, and carries the PCC entitlement (`App/FoundationModelsACP.entitlements`). The app is sandboxed: `list_directory`, `search`, and `AGENTS.md` loading read the disk and need a folder grant from the window; `read_file`, edits, and `run_command` (Zed's terminal, `terminal/*`) go through Zed and don't. Info.plist is generated from build settings; the shared scheme carries the debug switches below (off by default except `FM_ACP_LOG_STDERR`). `App/main.swift`: with `--acp` it wires stdin/stdout → `ACPConnection` → `FMAgent`; without it, it shows the setup window (`App/SetupApp.swift`). The project references the repo root as a local package.
- `Launcher/main.swift`: the "fm-acp-launcher" target (scheme "fm-acp-launcher"), a command-line tool on `ACPWire` only, with no entitlements. It finds the app by bundle ID and `execv`s `fm-acp --acp`; with no app installed it answers ACP itself (`auth_required`, TestFlight link). Shipped through the ACP Registry, signed with Developer ID and notarized by `release.yml`.
- `App/App Icon.icon`: the app icon (Icon Composer). The target sets `ASSETCATALOG_COMPILER_STANDALONE_ICON_BEHAVIOR = all`: without it the `.icns` stops at 128pt and App Store Connect upload fails.
- `App/PrivacyInfo.xcprivacy`: the app's privacy manifest; update it when code starts using another required-reason API (e.g. file timestamps, disk space, UserDefaults).
- `docs/adr/`: architecture decision records.
- `docs/releasing.md`: the release steps and the repository secrets the release workflow needs.
- `docs/app-store.md`: App Store Connect and TestFlight metadata, privacy answers, and review notes.
- `registry/fm-acp/`: the ACP Registry entry (`agent.json`; `icon.svg`, 16×16 `currentColor`, derived from the glyph in `icon-source.svg`).
- `.github/workflows/`: `lint.yml` (swift format, the registry entry), `pr-title.yml` (Conventional Commits titles; separate so title edits can't cancel code checks), `test.yml` (`swift test`, unsigned Xcode builds), `release.yml` (release-please, then the notarized launcher to the GitHub Release and the app to TestFlight, both built from the release tag; it also starts Lint and Test on release PRs, which `GITHUB_TOKEN` can't trigger otherwise). `release-please-config.json` and `.release-please-manifest.json` drive versions; release builds pass `MARKETING_VERSION` on the command line, so the project's own value only matters for local builds. `scripts/import-signing.sh` sets up signing in CI (one `.p12` per identity: merged Keychain Access exports lose identities on import). The filled-in `agent.json` goes only to the GitHub Release; `main` keeps a template.
- `scripts/package.sh` builds Release and writes `dist/fm-acp-darwin-aarch64.zip` + `.sha256`. `scripts/package-launcher.sh [binary]` zips the launcher into `dist/fm-acp-launcher-darwin-aarch64.zip`; given the notarized binary exported from Xcode, it also updates `agent.json`. `scripts/install.sh` installs the app into `~/Applications` and, if its zip exists, the launcher into `~/.local/bin`.

## Naming

- **ACP for Foundation Models**: the App Store Connect listing (the name TestFlight shows) and the Xcode project (`App/ACP for Foundation Models.xcodeproj`). In user-facing text, use it only where the user is sent to TestFlight.
- **Foundation Models ACP**: the app as installed — bundle `Foundation Models ACP.app`, window, Xcode target and scheme, and any user-facing text about the app.
- **Foundation Models**: the agent as Zed shows it — the ACP Registry `name`, the agent's ACP `title`, and the Zed settings key.
- **`fm-acp`**: binaries (`fm-acp`, `fm-acp-launcher`) and identifiers: the GitHub repo (`willswire/fm-acp`), bundle ID `com.willswire.fm-acp`, registry id, log subsystem, `FM_ACP_*` switches.

## Standing rules

- **Stdout is the protocol.** Every byte on stdout is an ACP message. Diagnostics go through `Log` (`os.Logger`, subsystem `com.willswire.fm-acp`); set `FM_ACP_LOG_STDERR=1` to mirror them to stderr. Never `print`.
- **Zero third-party dependencies.** Foundation, FoundationModels, `os`, and Swift Testing only.
- **`FMAgent` is the only module that imports `FoundationModels`.** `ACPWire` stays pure Foundation and must pass `swift test`.
- **Deep modules.** Keep interfaces small; callers of `FMAgent` never see token budgets, compaction, quota, or model availability.
- Swift 6 language mode, strict concurrency, macOS 27+, Apple silicon.

## Sources of truth

When code and memory disagree, check these:

- ACP v1 schema: `https://github.com/agentclientprotocol/agent-client-protocol/releases/latest/download/schema.json`, and the protocol docs at `https://agentclientprotocol.com/protocol/overview`.
- FoundationModels: Apple's documentation, and the SDK's `FoundationModels.swiftinterface` for exact signatures.
- ACP Registry: `agent.schema.json` and `CONTRIBUTING.md` in `https://github.com/agentclientprotocol/registry`.

## Checking your work

- `swift test` — ACPWire transcripts and coding tests, plus FMAgent tool-plumbing tests.
- `xcrun swift format lint --strict --recursive Sources Tests App Launcher Package.swift` — formatting, per `.swift-format`. Fix with `xcrun swift format format -i -r` on the same paths.
- Commit messages and PR titles are Conventional Commits (`feat:`, `fix:`, `chore:`…); release-please builds versions and the changelog from them.
- Agent behaviour is tested by hand in Zed with `dev: open acp logs`.

## Diagnostics

- Key events (session created + its tools, mode changes, compaction, each turn's stop reason and token count) are logged at `notice` level, which macOS keeps:
  `/usr/bin/log show --last 1h --predicate 'subsystem == "com.willswire.fm-acp"'`
  (use the full path: in zsh, `log` is a shell builtin).
- Zed keeps one agent process across threads; after installing a new build, quit and reopen Zed. Open threads come back through `session/load`.
- Saved sessions: `~/Library/Containers/com.willswire.fm-acp/Data/Library/Application Support/com.willswire.fm-acp/Sessions/` (Terminal needs Full Disk Access to list it).
- Debug switches (Xcode scheme environment, or Zed's `env` for the agent):
  - `FM_ACP_LOG_STDERR=1` — mirror logs to stderr.
  - `FM_ACP_SIMULATE_QUOTA_EXHAUSTED=1` — every prompt behaves as if the PCC quota ran out.
  - `FM_ACP_CONTEXT_SIZE=<tokens>` — pretend the context window is this small, to exercise compaction.
  - `FM_ACP_SIMULATE_MISSING_APP=1` (launcher) — act as if Foundation Models ACP.app isn't installed. Build copies of the app stay registered with LaunchServices, so deleting the installed app isn't enough to test this on a dev Mac.
