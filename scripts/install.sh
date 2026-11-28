#!/bin/zsh
# Installs Foundation Models ACP.app into ~/Applications from the distribution zip — the same
# artifact a release ships — and prints the Zed settings that launch it.
#
#   scripts/install.sh [path/to/fm-acp-darwin-aarch64.zip]
#
# Defaults to dist/fm-acp-darwin-aarch64.zip. If a .sha256 file sits next to the
# zip, the checksum is verified first. If dist/fm-acp-launcher-darwin-aarch64.zip
# exists (scripts/package-launcher.sh), the launcher is installed into ~/.local/bin
# and Zed is pointed at it, the way a registry install runs the agent.
set -euo pipefail

root=${0:A:h:h}
zip=${1:-"$root/dist/fm-acp-darwin-aarch64.zip"}
destination="$HOME/Applications"
installed="$destination/Foundation Models ACP.app"

[[ -f "$zip" ]] || { echo "error: $zip not found (run scripts/package.sh first)" >&2; exit 1; }

if [[ -f "$zip.sha256" ]]; then
    echo "==> Verifying checksum"
    (cd "${zip:h}" && shasum -a 256 -c "${zip:t}.sha256" >/dev/null) \
        || { echo "error: checksum mismatch for $zip" >&2; exit 1; }
fi

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

echo "==> Unpacking"
ditto -x -k "$zip" "$staging"
[[ -d "$staging/Foundation Models ACP.app" ]] || { echo "error: zip does not contain Foundation Models ACP.app" >&2; exit 1; }
codesign --verify --strict --deep "$staging/Foundation Models ACP.app"

if [[ -e "$installed" ]]; then
    existing_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$installed/Contents/Info.plist" 2>/dev/null || true)
    [[ "$existing_id" == "com.willswire.fm-acp" ]] \
        || { echo "error: $installed exists but isn't Foundation Models ACP (bundle id: ${existing_id:-unknown}); not replacing it" >&2; exit 1; }
    echo "==> Replacing existing install"
    rm -rf "$installed"
fi

mkdir -p "$destination"
mv "$staging/Foundation Models ACP.app" "$installed"
codesign --verify --strict --deep "$installed"

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$installed/Contents/Info.plist")
echo "==> Installed Foundation Models ACP $version at $installed"

command="$installed/Contents/MacOS/fm-acp"
args='["--acp"]'
launcher_zip="$root/dist/fm-acp-launcher-darwin-aarch64.zip"
if [[ -f "$launcher_zip" ]]; then
    launcher_dir="$HOME/.local/bin"
    echo "==> Installing fm-acp-launcher into $launcher_dir"
    mkdir -p "$staging/launcher" "$launcher_dir"
    ditto -x -k "$launcher_zip" "$staging/launcher"
    codesign --verify --strict "$staging/launcher/fm-acp-launcher"
    mv -f "$staging/launcher/fm-acp-launcher" "$launcher_dir/fm-acp-launcher"
    command="$launcher_dir/fm-acp-launcher"
    args='[]'
fi

cat <<EOF

Add this to Zed's settings.json (Zed: Open Settings):

  "agent_servers": {
    "Foundation Models": {
      "type": "custom",
      "command": "$command",
      "args": $args,
      "env": {}
    }
  }

Zed keeps one agent process running across threads: quit and reopen Zed
to start using this build.
EOF
