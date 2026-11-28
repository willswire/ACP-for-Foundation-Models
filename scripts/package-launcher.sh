#!/bin/zsh
# Zips fm-acp-launcher for the ACP Registry, writes its SHA-256, and points
# registry/fm-acp/agent.json at it.
#
#   scripts/package-launcher.sh [path/to/fm-acp-launcher]
#
# Pass the binary exported from Xcode's Organizer (Archive the "fm-acp-launcher"
# scheme → Distribute → Developer ID, notarized). With no argument it builds Release
# with the development signature instead: fine for local testing, not for release.
#
# Output: dist/fm-acp-launcher-darwin-aarch64.zip and its .sha256
set -euo pipefail

root=${0:A:h:h}
derived="$root/.build/xcode"
dist="$root/dist"
zip="$dist/fm-acp-launcher-darwin-aarch64.zip"
agent_json="$root/registry/fm-acp/agent.json"

if [[ $# -ge 1 ]]; then
    launcher=${1:A}
    [[ -x "$launcher" ]] || { echo "error: $launcher is not an executable" >&2; exit 1; }
    echo "==> Verifying Developer ID signature"
    details=$(codesign -dvv "$launcher" 2>&1)
    grep -q "^Authority=Developer ID Application" <<<"$details" \
        || { echo "error: $launcher isn't signed with a Developer ID Application certificate" >&2; exit 1; }
    grep -q "flags=.*runtime" <<<"$details" \
        || { echo "error: $launcher isn't built with the hardened runtime" >&2; exit 1; }
    release=1
else
    echo "==> Building Release (development signature)"
    xcodebuild \
        -project "$root/App/ACP for Foundation Models.xcodeproj" \
        -scheme "fm-acp-launcher" \
        -configuration Release \
        -destination "generic/platform=macOS" \
        -derivedDataPath "$derived" \
        -allowProvisioningUpdates \
        -quiet \
        build
    launcher="$derived/Build/Products/Release/fm-acp-launcher"
    release=0
fi

codesign --verify --strict "$launcher"
[[ "${launcher:t}" == "fm-acp-launcher" ]] \
    || { echo "error: the binary must be named fm-acp-launcher (agent.json runs ./fm-acp-launcher)" >&2; exit 1; }
version=$(otool -P "$launcher" | tail -n +3 | plutil -extract CFBundleShortVersionString raw -o - -)

echo "==> Zipping"
mkdir -p "$dist"
rm -f "$zip" "$zip.sha256"
# No --keepParent: the binary sits at the zip root, where agent.json's cmd expects it.
ditto -c -k "$launcher" "$zip"
(cd "$dist" && shasum -a 256 "${zip:t}" > "${zip:t}.sha256")
sha=$(cut -d' ' -f1 "$zip.sha256")

echo "==> fm-acp-launcher $version"
echo "    $zip"
echo "    sha256 $sha"

if (( release )); then
    echo "==> Updating ${agent_json#$root/}"
    url="https://github.com/willswire/ACP-for-Foundation-Models/releases/download/v$version/${zip:t}"
    # Line edits rather than plutil, which would reorder keys and escape slashes.
    sed -i '' -E \
        -e "s#^(  \"version\": )\"[^\"]*\"#\\1\"$version\"#" \
        -e "s#^(        \"archive\": )\"[^\"]*\"#\\1\"$url\"#" \
        -e "s#^(        \"sha256\": )\"[^\"]*\"#\\1\"$sha\"#" \
        "$agent_json"
    plutil -convert json -o /dev/null "$agent_json"   # still valid JSON
    echo "    attach ${zip:t} to the v$version GitHub Release"
else
    echo "    development build: ${agent_json#$root/} left unchanged"
fi
