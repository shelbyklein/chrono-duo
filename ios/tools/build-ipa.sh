#!/bin/zsh
# Build an unsigned arm64 Release .ipa for sideloading (AltStore, SideStore, Sideloadly, TrollStore, LiveContainer).
# Usage: ios/tools/build-ipa.sh [output-ipa-path]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(awk -F': ' '/MARKETING_VERSION:/ { gsub(/"/, "", $2); print $2; exit }' project.yml)
OUT="${1:-build/ChronoDuo-v${VERSION:-1.0}.ipa}"
OUT_ABS=$(cd "$(dirname "$OUT")" 2>/dev/null && pwd || (mkdir -p "$(dirname "$OUT")" && cd "$(dirname "$OUT")" && pwd))/$(basename "$OUT")

xcodegen generate >/dev/null

rm -rf build/Release-ipa-derived build/Payload
xcodebuild -project ChronoDuo.xcodeproj \
  -scheme ChronoDuo \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath build/Release-ipa-derived \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=NO \
  -quiet build

APP_PATH="build/Release-ipa-derived/Build/Products/Release-iphoneos/ChronoDuo.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "error: built app not found at $APP_PATH" >&2
  exit 1
fi

mkdir -p build/Payload
cp -R "$APP_PATH" build/Payload/ChronoDuo.app
# Strip any stale signature or profile so sideloaders sign cleanly.
rm -rf build/Payload/ChronoDuo.app/_CodeSignature build/Payload/ChronoDuo.app/embedded.mobileprovision

rm -f "$OUT_ABS"
(cd build && zip -qry "$OUT_ABS" Payload)
rm -rf build/Payload build/Release-ipa-derived

echo "Built $OUT_ABS ($(du -h "$OUT_ABS" | awk '{print $1}'))"
