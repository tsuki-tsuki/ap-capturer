#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CARGO_BIN="${CARGO_BIN:-cargo}"
OUT="$PWD/dist/notproton-local"
GENERATED="$OUT/generated"
python3 plugin/configure.py "${AP_CAPTURE_TARGET_CONFIG:-plugin/target.local.json}" "$GENERATED"
mkdir -p "$OUT" "$OUT/arm64" "$OUT/x86_64"
for pair in arm64:aarch64-apple-darwin x86_64:x86_64-apple-darwin; do
    arch=${pair%%:*}; target=${pair#*:}
    "$CARGO_BIN" build --release --locked --no-default-features --lib --target "$target"
    xcrun clang -arch "$arch" -mmacosx-version-min=15.0 -std=c17 -O2 -Wall -Wextra -Werror \
        -I"$GENERATED" -dynamiclib plugin/shim.c plugin/session.c plugin/control.c \
        "target/$target/release/libap_capture.a" \
        -framework Security -framework SystemConfiguration -framework CoreFoundation -lresolv -liconv \
        -o "$OUT/$arch/ap-capture.dylib"
done
xcrun lipo -create "$OUT/arm64/ap-capture.dylib" "$OUT/x86_64/ap-capture.dylib" -output "$OUT/ap-capture.dylib"
APP="$OUT/AP Capture.app"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources" "$OUT/AppIcon.iconset"
# Reuse upstream artwork without changing it; provide all standard macOS sizes.
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" src/assets/icon.png --out "$OUT/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" src/assets/icon.png --out "$OUT/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$OUT/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
python3 - "$APP" <<'PY'
import sys,plistlib
from pathlib import Path
values={'CFBundleIdentifier':'org.apcapturer.local.local','CFBundleName':'AP Capture',
'CFBundleExecutable':'APCapture','CFBundlePackageType':'APPL','CFBundleVersion':'4',
'CFBundleShortVersionString':'0.1.4','CFBundleIconFile':'AppIcon.icns',
'LSMinimumSystemVersion':'15.0','NSHighResolutionCapable':True}
with open(Path(sys.argv[1])/'Contents/Info.plist','wb') as f:plistlib.dump(values,f)
PY
xcrun swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$OUT/ModuleCache" -module-name APCaptureLocal \
    macos/Shared/CaptureTarget.swift macos/Shared/CapturePolicy.swift macos/Shared/PluginClient.swift macos/App/*.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$APP/Contents/Info.plist" \
    -o "$APP/Contents/MacOS/APCapture"
cp "$GENERATED/CaptureTarget.json" "$APP/Contents/Resources/CaptureTarget.json"
codesign --force --sign - "$OUT/ap-capture.dylib"
codesign --force --sign - "$APP"
codesign --verify --strict "$OUT/ap-capture.dylib"
codesign --verify --deep --strict "$APP"
cp "$GENERATED/46-ap-capture-local.conf" "$OUT/46-ap-capture-local.conf"
printf 'Built configured local package: %s\n' "$OUT"
