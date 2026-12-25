# Local NotProton backend implementation plan

> **For agentic workers:** Use superpowers:executing-plans to implement in-session.

**Goal:** Local-only, no-paid-account capture for Azur Promilia the configured shortcut.
**Architecture:** A universal NotProton library binds only ntdll's imported socket pointers in the matching game process. It redirects approved IPv4 UDP32001 sockets to an in-process native UDP relay using the existing Rust DatagramEngine. A native controller talks through a private authenticated Unix control socket. Windows and the optional Network Extension sources remain available.
**Spec:** ../investigations/2026-12-14-notproton-capture-backend.md plus the user's explicit instruction to implement and deploy only for this app ID.

## Constraints
- Compile-time the configured AppID, exact Windows game path and exact Wine prefix; unknown identity stays inactive.
- Descriptor apps restriction plus runtime identity checks; launcher and other games never arm.
- Explicit Start, IPv4 allowlist and UDP32001 only; no payload logs or automatic inventory files.
- Control socket private0700 directory,0600 socket; verify peer UID/PID and exact packaged controller executable. Controller verifies selected game process incarnation through its audit identity and Unix peer PID.
- One active relay, preserve socket semantics and peer identity; terminate an intercepted connection on stop/failure rather than leaking rekeyed data directly.
- No root, paid signing, Network Extension activation, SIP changes or system routing changes.

## Tasks
- [x] Implement and test strict process/app/prefix/endpoint policy.
- [x] Implement native socket shim, transactional image-local import rebinding and in-process Rust relay; test with dlopen on arm64/Rosetta fixtures.
- [x] Add private local control protocol and plugin-native controller Start/Stop/status/export, retaining optional extension frontend.
- [x] Package ad-hoc universal plugin and app; install only matching descriptor and package locally after passing tests.
- [x] Final code review, full native test suite, document live restart/login acceptance and any blockers.

## Ledger
- Existing staged macOS changes belong to this task and are preserved. Git hardware signing was unavailable; do not disable user's signing configuration.
- User explicitly selected NotProton plugin approach and local-only deployment. No further design approval loop is needed.
- Validated the configured shortcut points to the Azur Promilia launcher; only the child AZUPRO_JP/AzurPromiliaJP.exe is eligible to intercept.

- Final review identified blocking syscalls under the capture lock, a short-address receive read, a non-CLOEXEC duplicate, and stale UI replies. Fixed: unlock before unselected calls; require native O_NONBLOCK on selected sockets (Darwin send flags alone are insufficient); receive into bounded local sockaddr storage; use F_DUPFD_CLOEXEC; invalidate asynchronous UI state by generation.
- Additional Wine compatibility: map by kernel socket identity via own-process proc_pidfdinfo, preserving temporary/duplicate views. The original Wine FD is not confused with a recycled number. Closing a temporary view does not end a live underlying socket.
- Validation: arm64/Rosetta late-dlopen native socket fixtures pass, including guard-page receive buffers, exact identity denials, unauthorized controller rejection, unrelated UDP/TCP, temporary duplicates, local/peer reporting, MSG_PEEK, and Stop during an unrelated blocking stream send. Production plugin + real Swift IPC test passes.
- Shared validation: 38 Rust tests, Swift identity/exec/FFI tests, Clippy with warnings denied, native frontend build and ad-hoc signature verification pass.
- Live game loading/login remains unverified until the user enables the plugin for this shortcut and restarts the game. No running game was modified or interrupted during testing.

- Local deployment completed under NotProton plugins/ap-capture, with matching descriptor. No global plugin defaults or Steam launch options changed. User must enable the per-game row and restart the game; no attempt was made to replace/inject into the running process.

## Single-button UX revision

User requested the upstream Start listener flow. The native frontend now discovers the authenticated game plugin automatically and sends an empty Start request to enable game-derived endpoint discovery. No manual PID/IP or BPF/admin lookup is needed. Selection remains limited to the hard-coded app/game/prefix, IPv4 UDP32001, and one pinned socket/endpoint. Existing explicit-allowlist requests remain compatible. Tests cover no-IP Start, unrelated traffic bypass, retarget refusal, native game discovery and ambiguous-game refusal.
