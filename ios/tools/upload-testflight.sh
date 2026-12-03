#!/bin/zsh
# Archive Release build and upload to TestFlight via App Store Connect API key.
set -e
cd "$(dirname "$0")/.." || exit 1
source ~/.appstoreconnect/config
xcodegen generate >/dev/null
mkdir -p build
xcodebuild -project ChronoDuo.xcodeproj -scheme ChronoDuo -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath build/ChronoDuo.xcarchive \
  -derivedDataPath build \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8" \
  -authenticationKeyID "$KEY_ID" \
  -authenticationKeyIssuerID "$ISSUER_ID" \
  archive
xcodebuild -exportArchive \
  -archivePath build/ChronoDuo.xcarchive \
  -exportOptionsPlist tools/ExportOptions.plist \
  -exportPath build/export \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8" \
  -authenticationKeyID "$KEY_ID" \
  -authenticationKeyIssuerID "$ISSUER_ID"
