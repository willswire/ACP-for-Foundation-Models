#!/bin/zsh
# CI only: imports signing identities into a temporary keychain, installs a
# provisioning profile if one is given, and writes the App Store Connect API key.
#
#   scripts/import-signing.sh
#
# Reads (from the environment):
#   DEVELOPER_ID_P12_BASE64, DISTRIBUTION_P12_BASE64, INSTALLER_P12_BASE64
#                                                    identities to import, one per .p12; set
#                                                    only the ones the job needs (at least one)
#   P12_PASSWORD                                     the password of every .p12
#   APP_STORE_CONNECT_KEY_BASE64                     the .p8 API key
#   MAC_APP_STORE_PROFILE_BASE64 (optional)          provisioning profile to install
# Writes to $GITHUB_ENV: APP_STORE_CONNECT_KEY_PATH, and PROFILE_NAME if a profile was installed.
set -euo pipefail

: "${RUNNER_TEMP:?run this in GitHub Actions}"
keychain="$RUNNER_TEMP/signing.keychain-db"
keychain_password=$(openssl rand -base64 24)

echo "==> Importing signing identities"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
# One .p12 per identity: Keychain Access gives every export the same localKeyID, so
# identities merged into one .p12 collapse into one when it's imported.
count=0
for name in DEVELOPER_ID DISTRIBUTION INSTALLER; do
    var="${name}_P12_BASE64"
    [[ -n "${(P)var:-}" ]] || continue
    echo "    $var"
    p12="$RUNNER_TEMP/${name:l}.p12"
    print -rn -- "${(P)var}" | base64 --decode -o "$p12"
    security import "$p12" -P "$P12_PASSWORD" -A -t cert -f pkcs12 -k "$keychain" >/dev/null
    rm -f "$p12"
    count=$((count + 1))
done
(( count > 0 )) || { echo "error: no *_P12_BASE64 identity given" >&2; exit 1; }
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
# No -p codesigning, so the installer identity is listed too.
security find-identity -v "$keychain" | sed 's/^/    /'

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
