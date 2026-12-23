#!/bin/zsh
# Builds, signs, notarises and packages Crossplay as a DMG.
# Usage: scripts/release.sh [--skip-notarize] [version]
# One-time setup: docs/signing.md
set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
cd "${0:A:h}/.."

skip_notarize=0
version=""
for arg in "$@"; do
  case "$arg" in
    --skip-notarize) skip_notarize=1 ;;
    -*) echo "Unknown option: $arg" >&2; exit 2 ;;
    *) version="$arg" ;;
  esac
done
if [[ -z "$version" ]]; then
  version=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' project.yml | head -n 1)
fi
[[ -n "$version" ]] || { echo "No version given and no MARKETING_VERSION in project.yml." >&2; exit 2; }

NOTARY_PROFILE="${NOTARY_PROFILE:-crossplay-notary}"
out=build/release
archive=$out/Crossplay.xcarchive
export_dir=$out/export
app=$export_dir/Crossplay.app
dmg=$out/Crossplay-$version.dmg
derived=$out/dd
identity="Developer ID Application"
export_options=scripts/ExportOptions-DeveloperID.plist

use_api_key=0
if [[ -n "${ASC_KEY_PATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  use_api_key=1
fi

auth_args=()
notary_args=(--keychain-profile "$NOTARY_PROFILE")
if (( use_api_key )); then
  auth_args=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  notary_args=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
fi

step() { print -r -- "==> $*"; }
fail() { print -u2 -r -- "error: $*"$'\n'"See docs/signing.md."; exit 1; }

# Submits a file to the notary service and waits. On rejection prints the log and exits.
notarize() {
  local file=$1 result id verdict
  result=$(xcrun notarytool submit "$file" "${notary_args[@]}" --wait --output-format json) \
    || { print -r -- "$result"; fail "notarytool submit failed for $file"; }
  id=$(print -r -- "$result" | plutil -extract id raw -o - - 2>/dev/null || true)
  verdict=$(print -r -- "$result" | plutil -extract status raw -o - - 2>/dev/null || true)
  if [[ "$verdict" != "Accepted" ]]; then
    [[ -n "$id" ]] && { xcrun notarytool log "$id" "${notary_args[@]}" || true; }
    fail "notarisation of $file ended with status '${verdict:-unknown}'"
  fi
}

# Checks that the profile can sign this app for Developer ID, installs it where
# Xcode looks, and writes manual-signing export options next to the build.
use_profile() {
  local source=$1 decoded team bundle_id all_devices app_id uuid profiles
  [[ -f "$source" ]] || fail "provisioning profile not found: $source"
  decoded=$(security cms -D -i "$source" 2>/dev/null) && [[ -n "$decoded" ]] \
    || fail "not a provisioning profile: $source"
  team=$(plutil -extract teamID raw -o - "$export_options") \
    || fail "no teamID in $export_options"
  bundle_id=$(sed -n 's/^ *PRODUCT_BUNDLE_IDENTIFIER: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' project.yml | head -n 1)
  [[ -n "$bundle_id" ]] || fail "no PRODUCT_BUNDLE_IDENTIFIER in project.yml"
  all_devices=$(print -r -- "$decoded" | plutil -extract ProvisionsAllDevices raw -o - - 2>/dev/null) || all_devices=""
  [[ "$all_devices" == true ]] \
    || fail "not a Developer ID profile (ProvisionsAllDevices is not true): $source"
  app_id=$(print -r -- "$decoded" | plutil -extract 'Entitlements.com\.apple\.application-identifier' raw -o - - 2>/dev/null) || app_id=""
  [[ "$app_id" == "$team.$bundle_id" ]] \
    || fail "profile is for '${app_id:-no app}', not '$team.$bundle_id': $source"
  uuid=$(print -r -- "$decoded" | plutil -extract UUID raw -o - - 2>/dev/null) \
    || fail "no UUID in the provisioning profile: $source"

  profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  mkdir -p "$profiles" "$out"
  [[ "$source" -ef "$profiles/$uuid.provisionprofile" ]] \
    || cp "$source" "$profiles/$uuid.provisionprofile"

  local options=$out/ExportOptions.plist
  cp "$export_options" "$options"
  plutil -replace signingStyle -string manual "$options"
  plutil -insert signingCertificate -string "$identity" "$options"
  plutil -insert provisioningProfiles -dictionary "$options"
  plutil -insert "provisioningProfiles.${bundle_id//./\\.}" -string "$uuid" "$options"
  export_options=$options

  archive_signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" PROVISIONING_PROFILE_SPECIFIER="$uuid")
  export_signing=()
}

step "Preflight"
if [[ "${ALLOW_DIRTY:-0}" != 1 && -n "$(git status --porcelain)" ]]; then
  fail "working tree is not clean (set ALLOW_DIRTY=1 to override)"
fi
command -v xcodegen >/dev/null || fail "xcodegen is not installed (brew install xcodegen)"
command -v hdiutil >/dev/null || fail "hdiutil is not available"
# The DMG is signed with the identity even when the API key handles the rest.
identities=$(security find-identity -v -p codesigning)
[[ "$identities" == *"Developer ID Application"* ]] \
  || fail "no Developer ID Application identity in the keychain"
if (( ! skip_notarize )); then
  # A cheap authenticated call proves the profile or key works.
  xcrun notarytool history "${notary_args[@]}" >/dev/null 2>&1 \
    || fail "notary credentials not usable (profile '$NOTARY_PROFILE' or the ASC_* key)"
fi
# A stored profile means manual signing, so Apple is asked to create nothing.
archive_signing=(-allowProvisioningUpdates "${auth_args[@]}")
export_signing=(-allowProvisioningUpdates "${auth_args[@]}")
if [[ -n "${DEVELOPER_ID_PROFILE_PATH:-}" ]]; then
  use_profile "$DEVELOPER_ID_PROFILE_PATH"
fi

step "Generating the Xcode project"
xcodegen generate

step "Archiving Crossplay $version"
rm -rf "$archive" "$export_dir"
xcodebuild archive \
  -project Crossplay.xcodeproj \
  -scheme Crossplay \
  -configuration Release \
  -archivePath "$archive" \
  -derivedDataPath "$derived" \
  "${archive_signing[@]}" \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)"

step "Exporting with Developer ID"
xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportOptionsPlist "$export_options" \
  -exportPath "$export_dir" \
  "${export_signing[@]}"

step "Verifying the export"
codesign --verify --deep --strict --verbose=2 "$app"
entitlements=$(codesign -d --entitlements - "$app" 2>&1)
[[ "$entitlements" == *com.apple.application-identifier* ]] \
  || fail "application-identifier entitlement missing from the export"
signature=$(codesign -dv "$app" 2>&1)
[[ "$signature" == *"flags=0x10000(runtime)"* ]] \
  || fail "Hardened Runtime flag missing from the export"

if (( ! skip_notarize )); then
  step "Notarising the app"
  zip=$out/Crossplay-$version.zip
  rm -f "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  notarize "$zip"
  xcrun stapler staple "$app"
fi

step "Building the DMG"
rm -f "$dmg"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Crossplay.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Crossplay $version" -srcfolder "$stage" -format UDZO -ov "$dmg"
codesign --sign "$identity" --timestamp "$dmg"

if (( skip_notarize )); then
  print -u2 -r -- "WARNING: --skip-notarize: $dmg is not notarised and Gatekeeper will reject it."
else
  step "Notarising the DMG"
  notarize "$dmg"
  xcrun stapler staple "$dmg"

  step "Final checks"
  spctl -a -vv -t exec "$app"
  spctl -a -vv -t open --context context:primary-signature "$dmg"
  xcrun stapler validate "$app"
  xcrun stapler validate "$dmg"
fi

step "Done"
print -r -- "$dmg"
shasum -a 256 "$dmg"
