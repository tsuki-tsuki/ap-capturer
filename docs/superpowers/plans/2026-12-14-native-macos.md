# Native macOS Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Native Apple Silicon app using the upstream Rust decoder and a narrowly scoped macOS transparent proxy.

**Architecture:** Rust collector exposed as a static C ABI library processes synthetic per-flow IP envelopes around UDP datagrams. A Swift Network Extension owns OS-approved flows and a native controller configures capture and retrieves JSON over provider messaging. Windows retains WinDivert.

**Tech Stack:** Rust, Swift, SwiftUI, NetworkExtension, Network.framework, Security, Xcode SDK.

**Spec:** ../specs/2026-12-14-ap-capturer-macos-design.md, superseded by approved transparent proxy design in this conversation.

## Global Constraints

- Only explicit IPv4 server addresses and UDP 32001; no wildcard rules.
- Verify selected process incarnation and executable before reading payloads; absent metadata means direct passthrough.
- No raw packet logging, DNS changes, default routes, or broad packet interception on macOS.
- Keep Windows backend and export schema intact; capture remains experimental until a live game login is verified.
- Signing/provisioning is required for extension activation; do not disable SIP or other host protections.

## Review Focus

- PID reuse or missing identity must never select a different process.
- UDP sockets can use multiple endpoints; disallowed datagrams must never reach the decoder.
- Held/retransmitted KCP packets must preserve session and direction.
- Missing signing must produce an actionable build/run limitation rather than a claimed successful capture.
- Stop/errors must release all flows and in-memory decrypted data.

### Task 1: Shared Rust datagram engine
Files: src/listener/{mod,collector,transport,datagram}.rs, src/ffi.rs, Cargo.toml, include/ap_capture.h.
- [x] Separate address metadata from WinDivert; target-gate Windows run loop.
- [x] Test datagram direction, limits, isolation, and handshake/replay preservation.
- [x] Add per-flow collector and bounded callback C ABI; no dump option in the macOS engine.
- [x] Run cargo test --locked --no-default-features and native library build.

### Task 2: macOS policy and bridge
Files: macos/Shared/*.swift, macos/Extension/*.swift, macos/Tests/*.
- [x] Test exact IPv4/port/process policy, absent tokens, and stale process identity.
- [x] Implement UDP transparent proxy with OS rules and per-flow Rust contexts.
- [x] Bound flow count, inactivity, queueing, and export messages; forward with Network.framework.
- [x] Typecheck and execute policy tests; exercise FFI with synthetic UDP traffic.

### Task 3: Controller and packaging
Files: macos/App/*.swift, macos/Resources/*, macos/build.sh, README.macos.md.
- [x] Native controller: configure PID and server allowlist, activate extension, Start/Stop, export JSON.
- [x] Add reproducible signed/unsigned build scripts and entitlements; unsigned builds cannot activate capture.
- [x] Build native binaries, document signing and live validation steps.
- [x] Review complete diff and fix important findings; report tests and live-validation limitations.

## Ledger

- User explicitly requested implementation in this fork and approved Rust with a Swift networking bridge. Continue implementation in-session without another planning approval loop.
- Replaced utun design with approved transparent proxy to keep OS capture rules restricted by UDP port and server address.

- Task 1: 38 Rust tests pass, including original replay/crypto tests and a complete handshake/GCM scenario through the datagram transport. Native clippy with warnings denied passes.
- Task 2: Swift audit identity, actual same-PID/same-executable exec, endpoint validation, inventory ownership, Swift/Rust ABI and local UDP tests pass. Both Swift targets typecheck.
- Task 3: native app/extension build and ad-hoc signature verification pass. Ad-hoc preview omits restricted entitlements; live activation requires real signing/provisioning.
- Final review: fresh reviewer identified missing original audit-token binding and stale/mixed inventory. Fixed with exact stored kernel token and one-flow InventorySession. Exec and session-isolation regression tests pass. Added stopped-start guard to prevent queued startup after shutdown; suite/build verified.
- Validation limit: no signed Network Extension or game login was performed; no production network settings were changed. Windows runtime testing remains with its existing workflow.
- Implementation choices: Apple Silicon macOS 15+; explicit IPv4 server allowlist/manual PID selection; one active relay; export only while its session is active. These narrow the initial port and avoid broad discovery/capture.
- Manual UI verification: native preview opens and renders PID/server controls. Start without provisioning displays the signing requirement and leaves active flows at zero. Both app and proxy are arm64 Mach-O executables; final bundle verification passed.
