#!/bin/bash
# Builds the same SwiftUI sources for a native, locally signed Mac preview.
set -euo pipefail
source "$(dirname "$0")/MacToolchain.sh"
app="$PWD/.build/Swaram.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
cp -R App/Resources/* App/Assets.xcassets/Backwaters.imageset/Backwaters.png "$resources/"
for locale in en ml; do
    mkdir -p "$resources/$locale.lproj"
    if [[ "$locale" == en ]]; then
        echo '"NSMicrophoneUsageDescription" = "Record speeches and transcribe them in Malayalam on this Mac.";' > "$resources/$locale.lproj/InfoPlist.strings"
    else
        echo '"NSMicrophoneUsageDescription" = "പ്രസംഗം റെക്കോർഡ് ചെയ്ത് ഈ മാക്കിൽ മലയാളത്തിൽ എഴുതാൻ മൈക്ക് ആവശ്യമാണ്.";' > "$resources/$locale.lproj/InfoPlist.strings"
    fi
done
iconset="$build/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" App/Assets.xcassets/AppIcon.appiconset/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" App/Assets.xcassets/AppIcon.appiconset/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>in.bodhish.Swaram.preview</string>
<key>CFBundleName</key><string>Swaram</string>
<key>CFBundleDisplayName</key><string>Swaram</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Swaram</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2.1</string>
<key>CFBundleVersion</key><string>4</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSMicrophoneUsageDescription</key><string>Swaram uses the microphone to record speeches on this Mac.</string>
</dict></plist>
PLIST
"${swift[@]}" -parse-as-library "${core[@]}" App/Views/*.swift App/SwaramApp.swift "${link[@]}" -o "$app/Contents/MacOS/Swaram"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
