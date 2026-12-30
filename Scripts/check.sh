#!/bin/bash
# Optional first argument: a short Malayalam PCM 16 kHz mono CAF.
set -euo pipefail
source "$(dirname "$0")/MacToolchain.sh"
[[ "$(plutil -extract UIBackgroundModes.0 raw App/Info.plist)" == "audio" ]]
plutil -lint App/Info.plist App/PrivacyInfo.xcprivacy App/*.lproj/InfoPlist.strings Swaram.xcodeproj/project.pbxproj
shasum -a 256 -c <<'HASHES'
f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31  App/Resources/silero_vad.onnx
f00f25e36f8c93b2fa5dc013551082da6084efc23154eab9f60aaf35500659e4  App/Resources/ta-te-kn-ml.tzf
HASHES
"${swift[@]}" -parse-as-library -I "$native/Headers" -I "$build" -strict-concurrency=complete -typecheck \
    "${core[@]}" App/Views/*.swift App/SwaramApp.swift
# Type-check UIKit, audio sessions and sharing via the Mac Catalyst SDK.
sdk=$(xcrun --show-sdk-path)
support="$sdk/System/iOSSupport"
flags=(-sdk "$sdk" -target "$(uname -m)-apple-ios17.0-macabi" -F "$support/System/Library/Frameworks" -I "$support/usr/include" -I "$support/usr/lib/swift" -I "$native/Headers" -parse-as-library)
mkdir -p "$build/ios"
"${swift[@]}" "${flags[@]}" -emit-module -module-name TinyASR -emit-module-path "$build/ios/TinyASR.swiftmodule" "$tiny"/Sources/TinyASR/*.swift
"${swift[@]}" "${flags[@]}" -I "$build/ios" -typecheck -strict-concurrency=complete "${core[@]}" App/Views/*.swift App/SwaramApp.swift

"${swift[@]}" App/Audio/*.swift Tests/AudioSmoke.swift -o "$build/audio"
"$build/audio"
"${swift[@]}" App/Recognition/*.swift Tests/RecognitionChecks.swift "${link[@]}" -o "$build/recognition"
"$build/recognition" App/Resources "$@"
"${swift[@]}" "${core[@]}" Tests/ArchiveChecks.swift "${link[@]}" -o "$build/archive"
"$build/archive" "$@"

"${swift[@]}" -O App/Audio/*.swift Tests/RecordingTailChecks.swift -o "$build/recording-tail"
"$build/recording-tail"
"${swift[@]}" -O App/Recognition/LiveDecoder.swift Tests/LiveDecoderChecks.swift "${link[@]}" -o "$build/live-decoder"
"$build/live-decoder" App/Resources "${@:1:1}"
"${swift[@]}" App/Audio/*.swift App/Recognition/LiveDecoder.swift App/Library/LiveTranscript.swift \
    Tests/LiveTranscriptChecks.swift "${link[@]}" -o "$build/live-pipeline"
"$build/live-pipeline" "${@:1:1}"

"${swift[@]}" -O App/Recognition/*.swift App/Library/KeySentences.swift Tests/KeySentencesChecks.swift "${link[@]}" -o "$build/keys"
"$build/keys"
"${swift[@]}" "${core[@]}" Tests/OverviewChecks.swift "${link[@]}" -o "$build/overview"
"$build/overview"
"${swift[@]}" "${core[@]}" Tests/ExportPrivacyChecks.swift "${link[@]}" -o "$build/export-privacy"
"$build/export-privacy"
