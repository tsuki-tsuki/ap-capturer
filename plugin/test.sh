#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CARGO_BIN="${CARGO_BIN:-cargo}"
python3 plugin/tests/configuration.py
GENERATED="$PWD/dist/plugin-tests/generated"
python3 plugin/configure.py plugin/tests/target.json "$GENERATED"
xcrun clang -I"$GENERATED" -std=c17 -Wall -Wextra -Werror plugin/tests/policy.c -o /private/tmp/ap-plugin-policy
/private/tmp/ap-plugin-policy
for pair in arm64:aarch64-apple-darwin x86_64:x86_64-apple-darwin; do
    arch=${pair%%:*}; target=${pair#*:}
    out="$PWD/dist/plugin-tests/$arch"
    mkdir -p "$out/fake-unix" "$out/AP Capture.app/Contents/MacOS"
    "$CARGO_BIN" build --release --locked --no-default-features --lib --target "$target"
    xcrun clang -I"$GENERATED" -arch "$arch" -mmacosx-version-min=15.0 -std=c17 -O2 -Wall -Wextra -Werror \
        -dynamiclib -DAP_CAPTURE_TESTING plugin/shim.c plugin/session.c plugin/control.c \
        "target/$target/release/libap_capture.a" \
        -framework Security -framework SystemConfiguration -framework CoreFoundation -lresolv -liconv \
        -o "$out/ap-capture.dylib"
    xcrun clang -I"$GENERATED" -arch "$arch" -mmacosx-version-min=15.0 -O1 -dynamiclib plugin/tests/ntdllfixture.c -o "$out/fake-unix/ntdll.so"
    xcrun clang -I"$GENERATED" -arch "$arch" -mmacosx-version-min=15.0 -O1 -dynamiclib plugin/tests/loader.c -o "$out/npload.so"
    xcrun clang -I"$GENERATED" -arch "$arch" -mmacosx-version-min=15.0 -std=c17 -O1 -Wall -Wextra -Werror \
        plugin/tests/integration.c -o "$out/AP Capture.app/Contents/MacOS/APCapture"
    for file in "$out/ap-capture.dylib" "$out/fake-unix/ntdll.so" "$out/npload.so" "$out/AP Capture.app/Contents/MacOS/APCapture"; do
        codesign --force --sign - "$file"
    done
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=0 SteamAppId=424242 \
        WINEPREFIX='/private/tmp/ap-capture-fixture/pfx' \
        SteamGameId=1822105549144064 AP_FIXTURE_UNREADY=1 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" --bootstrap
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=0 SteamAppId=424242 \
        WINEPREFIX='/private/tmp/ap-capture-fixture/pfx' \
        SteamGameId=1822105549144064 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" --automatic
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=0 SteamAppId=424242 \
        WINEPREFIX='/private/tmp/ap-capture-fixture/pfx' \
        SteamGameId=1822105549144064 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" --preconnected
    cp "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/unauthorized-client"
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=0 SteamAppId=424242 \
        WINEPREFIX='/private/tmp/ap-capture-fixture/pfx' \
        SteamGameId=1822105549144064 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" "$out/unauthorized-client"
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=424241 \
        WINEPREFIX='/private/tmp/ap-capture-fixture/pfx' \
        SteamGameId=424241 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" --inert
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=424242 SteamAppId=424242 \
        WINEPREFIX='/tmp/not-azur-promilia' SteamGameId=424242 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" --inert
    AP_CAPTURE_LOCAL_PLUGIN=1 STEAM_COMPAT_APP_ID=424242 SteamAppId=424242 \
        WINEPREFIX='/private/tmp/ap-capture-fixture/pfx' \
        AP_FIXTURE_IMAGE='Z:\other\AzurPromiliaJP.exe' SteamGameId=424242 \
        "$out/AP Capture.app/Contents/MacOS/APCapture" "$out/fake-unix/ntdll.so" "$out/ap-capture.dylib" "$out/npload.so" --inert
    echo "$arch plugin integration passed"
done
