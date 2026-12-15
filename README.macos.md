# AP Capture for macOS and NotProton

The native SwiftUI app follows upstream's Kibo bag layout, counts Kibos and building
workers using the shared Rust engine, and supports Copy JSON and Export JSON.
The universal native plugin supplies the capture backend for NotProton/CrossOver.
It uses ordinary ad-hoc signing; a paid Apple developer account is not required.

## Configure and build

Each build is scoped to one user's Azur Promilia JP Steam shortcut. No personal
AppID, Wine prefix or game-installation path is included in the repository.

1. Copy `plugin/target.example.json` to `plugin/target.local.json` (Git ignores it).
2. Replace its synthetic values with the shortcut's numeric AppID, absolute native
   Wine prefix, and absolute Windows path to `AzurPromiliaJP.exe`.
3. Build and test:

```sh
plugin/build.sh
plugin/test.sh
plugin/test-control.sh
```

`AP_CAPTURE_TARGET_CONFIG` can select another local config file. Build configuration
is validated before generating the exact C admission policy, bundle AppID metadata,
and per-shortcut plugin descriptor under ignored `dist/` directories. Missing or
invalid configuration fails the build. No runtime environment override can widen
the compiled capture scope. Tests use their own synthetic configuration.

Building requires Apple Silicon macOS 15+, Xcode command-line tools, Python 3,
Rust 1.95+ with `aarch64-apple-darwin` and `x86_64-apple-darwin` targets, and NotProton
with plugin-host support. `CARGO_BIN`, `CARGO_HOME` and `RUSTUP_HOME` are supported.
`macos/build.sh` invokes the same plugin build. The built app needs no Rust toolchain.

## Install and capture

```sh
plugin/install-local.sh
open "$HOME/Library/Application Support/notproton/plugins/ap-capture/AP Capture.app"
```

The installer backs up the previous local package under `dist/local-install-backups`.
It writes only the app/library and descriptor under NotProton's user plugin directory,
plus registration for this app. It does not edit game files, global plugin defaults,
Steam shortcut options or network settings. Never run it with sudo.

Enable **Load local inventory capture plugin** only in the configured Azur Promilia
shortcut's per-game NotProton plugin settings. Restart the game after replacing the
library; an already-running game cannot reload it.

1. Open the game and return to the title screen.
2. Click **Start listener** in AP Capture; the matching game is discovered automatically.
3. Log in and enter the world. The status line counts Kibos as they arrive.
4. Building workers can take a few minutes. Wait for **including all N working at
   buildings** when that status is available.
5. Click **Copy JSON** or **Export JSON**, then **Stop listener**.

The upstream JSON schema and coverage qualifications are preserved. Stop clears
plugin inventory and closes the relayed connection; reconnect before a new capture.
If the game retains that socket at the title screen, restart it before capturing again.

## Capture restrictions

The plugin checks the configured AppID (including Steam's encoded shortcut GameID),
exact Wine prefix and exact Windows game image before it arms. Descriptor visibility
is also scoped to the AppID, but visibility alone is not the security boundary.
Launchers and unrelated games remain inactive. Only imports in the matching Wine
ntdll image are rebound; installed Wine files are never patched.

Only an already-nonblocking IPv4 game UDP connection to port 32001 is eligible.
Automatic discovery pins one socket and one unicast server endpoint. Existing
connected sockets with concrete local addresses are admitted only for their exact
eligible peer. Other interface-bound or blocking sockets remain direct. Endpoint
retargeting ends capture instead of extending its scope. Kernel socket identity
preserves selection across Wine's temporary duplicate descriptors.

A mode-0700 private directory and mode-0600 Unix control socket isolate IPC. Both
sides verify kernel audit-token process identity; the plugin additionally admits
only its packaged controller executable. Discovery refuses ambiguous game instances.
Status requests return count/building-worker summary text, not individual records.
Full JSON is retrieved only on Copy/Export. No packet logs or automatic account files
are saved. The downstream UDP relay binds loopback and filters the exact game peer.

Capture ends on Stop, controller heartbeat loss (15 seconds), 30-minute lease expiry,
120-second flow idle or process exit. A rewritten socket never falls back directly
after capture ends; a fresh game connection is required.

## Verification and limitations

`macos/test.sh` checks the shared Rust protocol/handshake/encryption engine and native
Swift bridge. `plugin/test.sh` covers arm64 and Rosetta import rebinding, connected
sendmsg, scatter/gather, metadata, short buffers, MSG_PEEK, duplicate descriptors,
Stop, client authentication and identity/endpoint denials. `plugin/test-control.sh`
checks the Swift controller against the synthetic plugin fixture.

For tests using an installed CrossOver runner, set `NOTPROTON_CROSSOVER_ROOT` to its
`CrossOver` directory. `python3 plugin/tests/wine-startup.py` exercises read-only Wine
startup. `python3 plugin/tests/wine-udp.py` uses a separate temporary prefix and local
UDP echo server; it additionally needs `x86_64-w64-mingw32-gcc`. No game or remote
server is used by those transport tests. Live compatibility can vary by runner/game
version; transport fixtures do not prove a complete real-game inventory export.

The earlier optional Network Extension experiment is documented separately in
[docs/README.network-extension.md](docs/README.network-extension.md); it is not used
by the NotProton package.
