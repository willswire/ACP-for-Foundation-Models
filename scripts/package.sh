#!/bin/zsh
# Builds Foundation Models ACP.app (Release), zips it for distribution, and writes its SHA-256.
#
#   scripts/package.sh
#
# Output: dist/fm-acp-darwin-aarch64.zip and dist/fm-acp-darwin-aarch64.zip.sha256
set -euo pipefail

root=${0:A:h:h}
derived="$root/.build/xcode"
dist="$root/dist"
app="$derived/Build/Products/Release/Foundation Models ACP.app"
zip="$dist/fm-acp-darwin-aarch64.zip"

echo "==> Building Release"
xcodebuild \
    -project "$root/App/ACP for Foundation Models.xcodeproj" \
    -scheme "Foundation Models ACP" \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$derived" \
    -allowProvisioningUpdates \
    -quiet \
    build

echo "==> Verifying signature and entitlement"
codesign --verify --strict --deep "$app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q "com.apple.developer.private-cloud-compute" \
    || { echo "error: PCC entitlement missing from $app" >&2; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")" == "fm-acp" ]] \
    || { echo "error: CFBundleExecutable is not fm-acp" >&2; exit 1; }

echo "==> Zipping"
mkdir -p "$dist"
rm -f "$zip" "$zip.sha256"
ditto -c -k --keepParent "$app" "$zip"
(cd "$dist" && shasum -a 256 "${zip:t}" > "${zip:t}.sha256")

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
echo "==> Foundation Models ACP $version"
echo "    $zip"
echo "    sha256 $(cut -d' ' -f1 "$zip.sha256")"
