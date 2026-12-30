#!/bin/bash
# Shared by the local checks and optional Mac preview. No system files are changed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
build="$PWD/.build/mac"
mkdir -p "$build"
swift=(xcrun swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5)
# Some upgraded standalone Apple CLT installations contain two SwiftBridging
# module maps. Hide the duplicate from this build alone using a VFS overlay.
include="$(xcode-select -p)/usr/include/swift"
if [[ -f "$include/module.modulemap" && -f "$include/bridging.modulemap" ]] &&
    grep -q 'module SwiftBridging' "$include/module.modulemap"; then
    touch "$build/empty"
    printf '{"version":0,"roots":[{"type":"file","name":"%s/bridging.modulemap","external-contents":"%s/empty"}]}' "$include" "$build" > "$build/overlay.yaml"
    swift+=(-vfsoverlay "$build/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$build/overlay.yaml")
fi
tiny="$PWD/.build/tiny"
revision=706a0c8591e524e80a542babc6b07658ccfcd8cb
if [[ ! -d "$tiny" ]]; then
    git clone --quiet --depth 1 --branch v0.3.0 https://github.com/cayde-6/TinyASRSwift.git "$tiny"
fi
if [[ "$(git -C "$tiny" rev-parse HEAD)" != "$revision" ]]; then
    echo 'Unexpected version of TinyASRSwift in .build/tiny' >&2
    exit 1
fi
native="$tiny/Vendor/CTinyASR.xcframework/macos-arm64_x86_64"
link=(-I "$native/Headers" -I "$build" "$build/libTinyASR.a" "$native/libtinyasr-mac.a" -framework Security -liconv)
if [[ ! -f "$build/libTinyASR.a" || ! -f "$build/TinyASR.swiftmodule" ]]; then
    "${swift[@]}" -O -parse-as-library -emit-library -static -emit-module -module-name TinyASR \
        -emit-module-path "$build/TinyASR.swiftmodule" -I "$native/Headers" \
        "$tiny"/Sources/TinyASR/*.swift -o "$build/libTinyASR.a"
fi
core=(App/Audio/*.swift App/Recognition/*.swift App/Library/*.swift)
