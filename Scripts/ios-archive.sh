#!/bin/bash
# Build a real device archive with no team or signing material. Never submits it.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! xcrun --sdk iphoneos --show-sdk-version >/dev/null 2>&1; then
    echo "Install Xcode with iOS support and select it in Xcode Settings → Locations." >&2
    exit 1
fi
xcodebuild -version
mkdir -p .build
output=$(mktemp -d "$PWD/.build/ios-check.XXXXXXXX")/Swaram.xcarchive
xcodebuild -quiet -project Swaram.xcodeproj -scheme Swaram -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$output" \
    -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    archive
python3 Scripts/check-project.py --archive "$output"
echo "Unsigned iOS checks passed. The archive is at $output"
