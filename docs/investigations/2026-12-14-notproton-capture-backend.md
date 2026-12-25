# NotProton capture backend feasibility

## Result

A NotProton-loaded native socket shim is the preferred no-paid-account candidate. It replaces the Windows-specific interception backend while retaining the Rust protocol/export engine. It does not require the Network Extension backend. This investigation establishes source and binary compatibility leads, not a working game capture.

## Evidence inspected

- NotProton/plugin-host/notproton_plugin.h exposes image callbacks, pointer counting and compare/exchange pointer replacement. api_redirect itself resolves defined image symbols, not imported libc symbols; it cannot simply be called with `_sendmsg` and assumed to work.
- NotProton/plugin-host/npload.c loads native libraries with dlopen for FEX. Its own comment notes that dyld interpose tables do not apply to late-loaded libraries. The plugin therefore needs explicit image-local import rebinding, with rollback if required imports cannot all be installed.
- NotProton/dylib/feats/compat_run.sh:4126-4143 wires the FEX plugin loader. The existing Discord plugin documents Rosetta DYLD insertion and FEX npload loading. The existing launcher graphics plugin is built ad-hoc signed for both architectures and reads Wine's Windows image identity before acting.
- The installed crossover-27.0.0.41428-fex runtime has native arm64 and x86_64 Mach-O Unix libraries. ws2_32.so delegates to ntdll.so; intercepting ws2_32 alone would miss the native UDP calls.
- Mach-O inspection identified `_connect`, `_sendmsg`, `_recvmsg`, `_send`, `_socket`, and `_close` imports in the native arm64 ntdll.so. Imports are static metadata; they do not prove which call path the game uses.
- Local Wine source dlls/ntdll/unix/socket.c uses sendmsg for async socket sends. It is supporting source evidence, not proof that this exact installed proprietary build has identical behavior.

## Proposed implementation

Keep the native Rust capture/export application. Package an optional universal NotProton plugin in this fork; enable it only for the intended game session. At runtime, verify the full Windows game image path and bottle/session identity before arming. Launcher, Steam, wineserver and other game processes remain inactive even if they inherit the library.

Prefer address redirection over decoding inline in socket callbacks. For an approved IPv4 game-server endpoint on UDP 32001, establish a per-socket local relay mapping, preserve the original destination, and redirect just that connection to the native Rust UDP relay. Preserve original peer/source metadata on the receive path. The relay uses an isolated DatagramEngine for the session and forwards to the original server. Other destinations, ports and TCP calls pass straight through. This avoids implementing KCP buffering inside a synchronous Winsock syscall shim.

Admission must happen before copying payloads to the helper. Use a private local control endpoint with restrictive permissions and verify peer process/session identity; do not expose an unauthenticated local proxy. Explicit Start consent, an endpoint allowlist, no packet logs and prompt teardown remain requirements. On failure after handshake substitution, terminate that relayed connection and require a fresh login; do not silently send re-keyed packets directly to the server.

## Required proof before committing to live use

1. Build an isolated fixture showing image-local import rebinding works after dlopen for arm64 and under Rosetta, including rollback. Do not patch all libc callers system-wide or globally in the process.
2. Exercise connect/sendmsg/recvmsg, connected and unconnected UDP, scatter/gather buffers, nonblocking/overlapped operation, MSG_PEEK, socket close/FD reuse and original-peer reporting against a controlled UDP server.
3. Verify game image identity is available when the plugin loads on both runners. If unavailable, remain inactive; never fall back to matching every Wine process.
4. Authenticate local registration and preserve per-flow Rust KCP/retransmission behavior. Test only approved endpoints being forwarded; no metadata/packet capture for unrelated processes.
5. Test a fresh game process launch with the plugin enabled. An already running game cannot gain this plugin through the normal launch-time mechanism. Verify a new login and actual inventory before claiming success.

## Alternatives considered

A Windows Winsock shim is another candidate if native rebinding cannot preserve Wine's socket semantics, but adds translated Windows hook/loading work. Broad utun routing or a system-wide packet-filter diversion does not meet the desired narrow capture scope without extra work. Passive BPF/tcpdump alone cannot replace this application's active handshake/key relay.

## Changes during investigation

Read local source, runtime import metadata and executable names. No library was injected into the running game, no game connection was changed, and no system capture/routing configuration was activated. Product implementation remains the earlier experimental Network Extension version; this report records the proposed replacement.
