# Native macOS AP Capture (experimental)

This fork adds an Apple Silicon macOS 15+ target. The game still runs in CrossOver;
AP Capture itself runs natively, without Wine or Rosetta. Rust retains the upstream
KCP reassembly, handshake relay, encryption and JSON exporter. A SwiftUI controller
and Swift Network Extension replace the Windows UI/capture path on macOS.

**Status:** native compilation and local protocol/identity/UDP bridge tests work.
Live CrossOver capture is not yet validated. A provisioned, signed Network Extension
is required before it can be tested against the game. An ad-hoc build runs the UI
but deliberately cannot activate capture. No SIP changes or Windows drivers are used.

## What can be captured

- Network Extension inclusion rules contain only the IPv4 addresses you enter,
  each with a `/32` prefix, UDP, and destination port `32001`. Empty lists,
  hostnames, wildcard/network addresses, loopback, multicast and link-local are rejected.
- Before opening or reading a matching flow, the extension compares the kernel's
  source-process audit token against the exact token saved when you inspected the
  game PID. It also verifies executable path, UID and process start time. PID reuse
  and same-PID `exec` cannot inherit the selection. A generic CrossOver/Wine signing
  identifier is never sufficient. If macOS cannot provide/verify identity, the flow
  remains direct and is not captured.
- Only one game UDP flow is relayed at once. Its remote endpoint is fixed; every
  incoming datagram batch is checked before decoding. A changed/unapproved endpoint
  closes that relay rather than expanding capture. Other flows stay direct.
- No default-route, DNS or packet-filter changes are made. Relay sockets belong to
  the extension, not to the selected game process, so they do not pass admission.
- The selected encrypted game session must be relayed in both directions, including
  its handshake. This is **not a passive inventory-only sniffer**. The protocol engine
  decrypts/re-encrypts the selected session and retains inventory updates; other game
  messages are transient. It does not intercept HTTPS launcher/login web traffic.
- macOS capture never honors `AP_CAPTURE_DUMP`; no packet/decrypted-payload logs or
  automatic inventory files are written. Inventory is exported only using Export JSON.
  Selected PID/path/token/server configuration is stored in macOS network preferences.
- Stop closes the flow and clears memory, including pending export data. Closing the
  controller requests Stop; loss of controller heartbeat ends capture within 15 seconds.
  Process exit/exec also ends capture, and a session has a 30-minute maximum duration.
  A fresh explicit Start nonce is required, so saved preferences alone cannot start capture.
- A new flow starts with empty inventory. Exports cannot mix flows or return a previous
  connection's snapshot. Export before stopping or closing the game.

CrossOver's process attribution and system-extension sandbox access to process metadata
still need a signed live test. If either check fails, we will keep capture disabled
rather than broaden it. This initial version requires IPv4 server endpoints, manual PID
selection, and a fresh login; it does not discover servers by sniffing all network traffic.

## Build and local tests

Requirements: Apple Silicon, macOS 15+, Xcode command line tools/SDK, Rust 1.95+,
and Python 3. The scripts use `xcrun swiftc`, without Xcode project generation.

```sh
macos/test.sh
macos/build-extension.sh
open 'dist/macos-extension/AP Capture.app'
```

`macos/test.sh` runs upstream and new Rust tests, Swift policy tests (including a real
child process exec regression), Swift/Rust ABI tests, an isolated loopback UDP roundtrip,
and typechecks both Swift targets. The UDP test is synthetic and does not exercise
Network Extension interception or game login. No extension is installed by testing.
A restrictive execution sandbox may deny the child-process or loopback test; run these
normally in Terminal rather than weakening the identity checks.

`CARGO_BIN` can override the cargo executable; ordinary `CARGO_HOME` and `RUSTUP_HOME`
variables work. The build outputs an ad-hoc-signed app and embedded system extension.
The preview intentionally omits restricted entitlements to allow its UI to launch.

## Build for live capture

Use your Apple Developer team to create explicit identifiers for the containing app
and its system extension, enable the appropriate Network Extension capability, and
create matching Developer ID provisioning profiles. The generated entitlements use
`app-proxy-provider-systemextension`; the containing app also needs system extension
installation. See Apple's [provider deployment guide](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment).

```sh
TEAM_ID=YOURTEAMID \
BASE_BUNDLE_ID=your.explicit.app.identifier \
SIGN_IDENTITY='Developer ID Application: Your Name (YOURTEAMID)' \
APP_PROFILE='/absolute/path/host.provisionprofile' \
EXT_PROFILE='/absolute/path/extension.provisionprofile' \
macos/build-extension.sh
```

The extension identifier is `$BASE_BUNDLE_ID.proxy`. Both profiles must authorize their
respective exact identifiers and generated entitlements. The script signs inside out
and verifies signatures; it does not upload, notarize, install, activate, or change
network settings. Copy the resulting app to `/Applications` before activating the
extension. Do not run the app as root. Activation and network configuration require
normal macOS consent. An app build is not evidence that provisioning is valid: macOS
performs that check during activation.

## Use after signing

1. Launch the game in CrossOver and leave it at the title screen. Find its **macOS**
   PID using Activity Monitor or a process listing. It must be the Wine process
   hosting the game executable, not Steam, wineserver, or the launcher.
2. If server endpoints are not known, log in once normally, inspect only that PID's
   socket metadata using `lsof -nP -a -p PID -iUDP`, and note the remote IPv4 address
   associated with `32001`. This does not capture payloads. An unconnected UDP socket
   may not expose its peer here; do not substitute a wildcard if no endpoint appears.
3. Return to title without restarting the game process. Enter its PID, click Inspect
   Process, and verify the displayed executable/command is the intended game. Enter
   only the relevant server IPv4 addresses. Re-inspect after any game process restart.
4. Click Activate Extension and approve it in System Settings if prompted. Click Start;
   wait for Connected before logging in and entering the world. Existing connections
   may not be intercepted, so start before a fresh game connection is made.
5. Wait for the inventory to arrive, including Kibos stationed at buildings, then Export
   JSON. Its format remains the upstream format. Upstream does not assert a complete
   Kibo bag; inspect coverage fields rather than assuming completeness.
6. Stop when done. Because session keys were relayed, the game may disconnect and
   needs a fresh login. Closing the app also stops capture.

## Live acceptance checks (not yet performed)

- Verify the extension receives the selected Wine process's audit token and can check
  it in its sandbox. Mismatch must leave the flow direct with zero payload reads.
- Confirm an unrelated process to the same server/port is declined, TCP/other ports
  never reach the decoder, and the extension's own relay sockets remain direct.
- Confirm a fresh title-screen login succeeds through the relay and known Kibo/item
  values match the export, including stationed Kibos.
- Verify Stop, app exit, app crash/heartbeat loss, game exit/exec, and reconnect clear
  the session and do not leave active capture. Confirm no packet dump files appear.

To remove configuration, stop capture and remove AP Capture's entry in System Settings
under Network / VPN & Filters (location varies by macOS). Remove the app through normal
macOS system-extension removal. The project does not install a privileged launch daemon.
