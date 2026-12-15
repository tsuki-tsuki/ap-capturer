# Native macOS AP Capture — approved design

## Goal
Add a native macOS target to ap-capturer for Azur Promilia running in CrossOver. Retain upstream Rust protocol handling and inventory JSON schema. Build in gaming-macos/ap-capturer.

## Architecture and alternatives
Retain Rust decoding, KCP reassembly, handshake substitution and encryption. Expose a per-flow datagram engine through a C ABI. A small Swift transparent proxy Network Extension owns OS UDP flows; a SwiftUI host handles system-extension activation, explicit capture configuration and deliberate JSON export.

The initial utun/host-route proposal is superseded: host routes could include unrelated traffic and require broader packet forwarding. A Wine socket hook was also considered but would depend on CrossOver internals. The user approved native Rust plus Apple's networking bridge, with narrow traffic scope taking priority over avoiding signing.

## Privacy boundary
OS rules include only explicit approved IPv4 /32 server endpoints on UDP 32001. Before any payload read, require the exact selected process audit token (including PID version), UID, executable path and start time. Unknown or inaccessible identity means decline the flow without opening it. Check every datagram endpoint, and never expand capture to a wildcard or every Wine process. Relay only one active flow; session inventory is isolated and cleared on replacement/close.

All selected game-session messages must transit the handshake and decrypt/re-encrypt relay; retain only inventory state for export. Disable packet dumps in the macOS engine. Save no automatic capture files, and export JSON only on user request. No DNS, default route, firewall, game-file or CrossOver changes.

## Lifecycle
The unprivileged host explicitly starts a provisioned, signed system extension. Require a fresh Start nonce in unpersisted start options. Stop clears flows and in-memory exports; game exit/exec, 15-second heartbeat loss and a 30-minute session limit also stop capture. Preserve direct handling of all rejected traffic. Do not weaken SIP or identity checks to get a live test working.

## Validation
Run upstream Rust replay/crypto tests and new datagram/FFI tests. Verify process selection against missing/invalid tokens, PID reuse and actual same-PID same-executable exec. Verify inventory isolation and bounded UDP/ABI behavior. Compile both native binaries and verify bundle signatures. Synthetic local UDP testing does not establish Network Extension or game compatibility. Signed live acceptance must validate Wine attribution, sandbox inspection, relay bypass, fresh game login, correct inventory and stop/crash cleanup.

## Current constraints
Initial target: Apple Silicon macOS 15+, explicit IPv4 servers and manually inspected game PID. A Developer ID identity and matching Network Extension provisioning profiles are required for live activation. Ad-hoc builds support UI preview and local tests. No signing identity was available during initial development. Live capture remains experimental until tested with the game.
