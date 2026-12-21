#!/bin/zsh
set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
cd "${0:A:h}/.."

xcodegen generate

xcodebuild archive \
  -project Crossplay.xcodeproj \
  -scheme Crossplay \
  -configuration Release \
  -archivePath build/Crossplay.xcarchive \
  -allowProvisioningUpdates

xcodebuild -exportArchive \
  -archivePath build/Crossplay.xcarchive \
  -exportOptionsPlist scripts/ExportOptions-DeveloperID.plist \
  -exportPath build/export \
  -allowProvisioningUpdates

codesign -dvv --entitlements - build/export/Crossplay.app
# Fails until the app is notarised; print only.
spctl -a -vv build/export/Crossplay.app || true
