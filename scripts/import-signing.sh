#!/bin/zsh
# CI only: imports signing identities into a temporary keychain, installs a
# provisioning profile if one is given, and writes the App Store Connect API key.
#
#   scripts/import-signing.sh
#
# Reads (from the environment):
#   SIGNING_CERTIFICATES_P12_BASE64, P12_PASSWORD    identities to import
#   APP_STORE_CONNECT_KEY_BASE64                     the .p8 API key
#   MAC_APP_STORE_PROFILE_BASE64 (optional)          provisioning profile to install
# Writes to $GITHUB_ENV: APP_STORE_CONNECT_KEY_PATH, and PROFILE_NAME if a profile was installed.
set -euo pipefail

: "${RUNNER_TEMP:?run this in GitHub Actions}"
keychain="$RUNNER_TEMP/signing.keychain-db"
keychain_password=$(openssl rand -base64 24)

echo "==> Importing signing identities"
print -rn -- "$SIGNING_CERTIFICATES_P12_BASE64" | base64 --decode -o "$RUNNER_TEMP/signing.p12"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$RUNNER_TEMP/signing.p12" -P "$P12_PASSWORD" -A -t cert -f pkcs12 -k "$keychain"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
rm -f "$RUNNER_TEMP/signing.p12"
security find-identity -v -p codesigning "$keychain" | sed 's/^/    /'

echo "==> Writing the App Store Connect API key"
key="$RUNNER_TEMP/AuthKey.p8"
print -rn -- "$APP_STORE_CONNECT_KEY_BASE64" | base64 --decode -o "$key"
echo "APP_STORE_CONNECT_KEY_PATH=$key" >> "$GITHUB_ENV"

if [[ -n "${MAC_APP_STORE_PROFILE_BASE64:-}" ]]; then
    echo "==> Installing the provisioning profile"
    profile="$RUNNER_TEMP/profile.provisionprofile"
    print -rn -- "$MAC_APP_STORE_PROFILE_BASE64" | base64 --decode -o "$profile"
    decoded=$(security cms -D -i "$profile")
    uuid=$(plutil -extract UUID raw -o - - <<<"$decoded")
    name=$(plutil -extract Name raw -o - - <<<"$decoded")
    for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
        mkdir -p "$dir"
        cp "$profile" "$dir/$uuid.provisionprofile"
    done
    echo "    $name ($uuid)"
    echo "PROFILE_NAME=$name" >> "$GITHUB_ENV"
fi
