#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Toolchain selection can be overridden without changing global shell configuration.
CARGO_BIN="${CARGO_BIN:-cargo}"
BASE_BUNDLE_ID="${BASE_BUNDLE_ID:-org.apcapturer.local}"
TEAM_ID="${TEAM_ID:-UNSIGNED}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
OUT="$PWD/dist/macos-extension"
APP="$OUT/AP Capture.app"
EXT_ID="$BASE_BUNDLE_ID.proxy"
EXT="$APP/Contents/Library/SystemExtensions/$EXT_ID.systemextension"
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    : "${APP_PROFILE:?Set APP_PROFILE to the host provisioning profile}"
    : "${EXT_PROFILE:?Set EXT_PROFILE to the extension provisioning profile}"
    [[ "$TEAM_ID" != UNSIGNED ]] || { echo 'Set TEAM_ID for signed builds.' >&2; exit 1; }
fi
# Validate before interpolating identifiers into XML.
[[ "$BASE_BUNDLE_ID" =~ ^[A-Za-z0-9]+([.-][A-Za-z0-9]+)+$ ]] || exit 1
[[ "$TEAM_ID" =~ ^[A-Za-z0-9]+$ ]] || exit 1
"$CARGO_BIN" build --release --locked --no-default-features --lib --target aarch64-apple-darwin
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EXT/Contents/MacOS"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos15.0 -module-cache-path "$OUT/ModuleCache" \
    -module-name APCaptureProxy -import-objc-header include/ap_capture.h \
    macos/Shared/*.swift macos/Extension/*.swift \
    target/aarch64-apple-darwin/release/libap_capture.a \
    -framework NetworkExtension -framework Network -framework Security -framework SystemConfiguration \
    -framework CoreFoundation -lresolv -liconv \
    -o "$EXT/Contents/MacOS/APCaptureProxy"
xcrun swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$OUT/ModuleCache" -module-name APCapture \
    macos/Shared/CapturePolicy.swift macos/Shared/ControlMessage.swift macos/NetworkExtensionApp/*.swift \
    -o "$APP/Contents/MacOS/APCapture"
python3 - "$APP" "$EXT" "$BASE_BUNDLE_ID" "$TEAM_ID" <<'PY'
import plistlib, sys
from pathlib import Path
app, ext, bundle, team = sys.argv[1:]
common = {'CFBundleVersion':'1', 'CFBundleShortVersionString':'0.1.2', 'LSMinimumSystemVersion':'15.0'}
for path, values in [
    (app, {'CFBundleIdentifier':bundle, 'CFBundleExecutable':'APCapture', 'CFBundleName':'AP Capture',
           'CFBundlePackageType':'APPL', 'NSHighResolutionCapable':True,
           'NSSystemExtensionUsageDescription':'Relay only your selected game process to approved servers on UDP 32001 to export inventory.'}),
    (ext, {'CFBundleIdentifier':bundle+'.proxy', 'CFBundleExecutable':'APCaptureProxy',
           'CFBundleName':'AP Capture Game Relay', 'CFBundlePackageType':'SYSX',
           'NetworkExtension':{'NEMachServiceName':team+'.'+bundle+'.proxy',
                              'NEProviderClasses':{'com.apple.networkextension.app-proxy':'CaptureProvider'}}})]:
    with open(Path(path)/'Contents/Info.plist', 'wb') as f: plistlib.dump(common | values, f)
for role in ['app','extension']:
    values = {'com.apple.developer.networking.networkextension':['app-proxy-provider-systemextension']}
    if role == 'app': values['com.apple.developer.system-extension.install'] = True
    else: values.update({'com.apple.security.app-sandbox':True, 'com.apple.security.network.client':True,
                         'com.apple.security.network.server':True})
    if team != 'UNSIGNED':
        values.update({'com.apple.application-identifier':team+'.'+bundle+('.proxy' if role=='extension' else ''),
                       'com.apple.developer.team-identifier':team})
    with open(Path(app).parent/(role+'.entitlements'), 'wb') as f: plistlib.dump(values, f)
PY
# Remove old provisioning if a previously signed output is rebuilt unsigned.
rm -f "$APP/Contents/embedded.provisionprofile" "$EXT/Contents/embedded.provisionprofile"
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    cp "$APP_PROFILE" "$APP/Contents/embedded.provisionprofile"
    cp "$EXT_PROFILE" "$EXT/Contents/embedded.provisionprofile"
fi
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    # Restricted Network Extension entitlements without provisioning can prevent
    # even the preview UI from launching. Ad-hoc previews intentionally omit them.
    codesign --force --sign - "$EXT"
    codesign --force --sign - "$APP"
else
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --entitlements "$OUT/extension.entitlements" "$EXT"
    codesign --force --sign "$SIGN_IDENTITY" --options runtime --entitlements "$OUT/app.entitlements" "$APP"
fi
codesign --verify --deep --strict "$APP"
printf 'Built %s\n' "$APP"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo 'Ad-hoc development build: UI can run; capture activation requires signing and provisioning.'
fi
