#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/dist/control-tests"
GENERATED="$PWD/dist/plugin-tests/generated"
python3 plugin/configure.py plugin/tests/target.json "$GENERATED"
mkdir -p "$out/fake-unix" "$out/AP Capture.app/Contents/MacOS" "$out/AP Capture.app/Contents/Resources"
cp "$GENERATED/CaptureTarget.json" "$out/AP Capture.app/Contents/Resources/"
cp dist/plugin-tests/arm64/ap-capture.dylib "$out/ap-capture.dylib"
xcrun clang -I"$GENERATED" -arch arm64 -mmacosx-version-min=15.0 -O1 -dynamiclib plugin/tests/ntdllfixture.c -o "$out/fake-unix/ntdll.so"
xcrun clang -I"$GENERATED" -arch arm64 -mmacosx-version-min=15.0 -O1 -dynamiclib plugin/tests/loader.c -o "$out/npload.so"
xcrun clang -I"$GENERATED" -arch arm64 -mmacosx-version-min=15.0 -std=c17 -O1 -Wall -Wextra -Werror plugin/tests/integration.c -o "$out/server-fixture"
xcrun swiftc -O -parse-as-library -target arm64-apple-macos15.0 -module-cache-path /private/tmp/ap-swift-cache \
    macos/Shared/CaptureTarget.swift macos/Shared/CapturePolicy.swift macos/Shared/PluginClient.swift plugin/tests/control-client.swift \
    -o "$out/AP Capture.app/Contents/MacOS/APCapture"
for f in "$out/ap-capture.dylib" "$out/fake-unix/ntdll.so" "$out/npload.so" "$out/server-fixture" "$out/AP Capture.app/Contents/MacOS/APCapture"; do codesign --force --sign - "$f"; done
python3 plugin/tests/control-test.py "$out"
