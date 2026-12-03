#!/bin/zsh
# Build, install, and launch Chrono Duo in an iOS Simulator, then screenshot.
# Usage: tools/sim.sh <shot-name> [launch args...]
set -e
cd "$(dirname "$0")/.." || exit 1
D="${SIM_DEVICE_ID:-}"
if [[ -z "$D" ]]; then
  D=$(xcrun simctl list devices available | grep -m1 -E "iPhone Duo|iPhone 17 Pro|iPhone 16 Pro" | grep -oE "[0-9A-F-]{36}")
fi
if [[ -z "$D" ]]; then
  echo "No available iPhone simulator found. Set SIM_DEVICE_ID=<uuid>." >&2
  exit 1
fi
xcodegen generate >/dev/null
xcodebuild -project ChronoDuo.xcodeproj -scheme ChronoDuo -destination "platform=iOS Simulator,id=$D" -derivedDataPath build -quiet build
xcrun simctl terminate "$D" com.shelbyklein.chronoduo 2>/dev/null || true
xcrun simctl install "$D" build/Build/Products/Debug-iphonesimulator/ChronoDuo.app
name=${1:-sim}; shift || true
xcrun simctl launch "$D" com.shelbyklein.chronoduo "$@" >/dev/null
sleep 4
mkdir -p shots
xcrun simctl io "$D" screenshot --display=1 "shots/$name.png"
