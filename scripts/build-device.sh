#!/bin/bash
# Build the signed MobileHarness scheme for a physical iPhone and optionally install it.
# Usage: scripts/build-device.sh [--install DEVICE_UDID_OR_NAME]
set -euo pipefail
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p)" == */CommandLineTools && -x /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
cd "$(dirname "$0")/.."
device=""
if [[ "${1:-}" == "--install" ]]; then
    device="${2:?--install requires a device UDID or name}"
elif [[ $# -gt 0 ]]; then
    echo "Usage: $0 [--install DEVICE_UDID_OR_NAME]" >&2
    exit 2
fi
if [[ ! -f Config/Local.xcconfig ]]; then
    echo "Create Config/Local.xcconfig from Config/Local.xcconfig.example (DEVELOPMENT_TEAM, PRODUCT_BUNDLE_IDENTIFIER) first." >&2
    exit 1
fi
derived_data="${MOBILEHARNESS_DEVICE_DERIVED_DATA:-build/DeviceDerivedData}"
xcodebuild -project MobileHarness.xcodeproj -scheme MobileHarness \
    -configuration Debug -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived_data" \
    -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
    build
app="$derived_data/Build/Products/Debug-iphoneos/MobileHarness.app"
codesign --verify --deep --strict "$app"
python3 scripts/resources/verify-app-agent-resources.py "$app"
python3 scripts/resources/verify-app-island-resources.py "$app"
python3 scripts/resources/verify-app-localizations.py "$app"
if [[ -n "$device" ]]; then
    xcrun devicectl device install app --device "$device" "$app"
fi
