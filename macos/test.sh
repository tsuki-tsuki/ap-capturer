#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CARGO_BIN="${CARGO_BIN:-cargo}"
"$CARGO_BIN" test --locked --no-default-features
"$CARGO_BIN" build --locked --no-default-features --lib --target aarch64-apple-darwin
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/ap-capture-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
xcrun clang macos/Tests/exec_fixture.c -o "$TEST_DIR/exec-fixture"
xcrun swiftc -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$TEST_DIR/ModuleCache" -import-objc-header include/ap_capture.h \
    macos/Shared/*.swift macos/Tests/BridgeTests.swift macos/Tests/main.swift \
    target/aarch64-apple-darwin/debug/libap_capture.a \
    -framework Security -framework SystemConfiguration -framework CoreFoundation -lresolv -liconv \
    -o "$TEST_DIR/tests"
AP_EXEC_FIXTURE="$TEST_DIR/exec-fixture" AP_CAPTURE_LOCAL_TESTS=1 "$TEST_DIR/tests"
xcrun swiftc -typecheck -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$TEST_DIR/ModuleCache" -import-objc-header include/ap_capture.h \
    macos/Shared/*.swift macos/Extension/*.swift
xcrun swiftc -typecheck -parse-as-library -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$TEST_DIR/ModuleCache" \
    macos/Shared/CaptureTarget.swift macos/Shared/CapturePolicy.swift macos/Shared/PluginClient.swift macos/App/*.swift
