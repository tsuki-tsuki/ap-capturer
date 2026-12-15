# AP Capture for macOS and NotProton

The native SwiftUI app follows upstream's Kibo bag layout, counts Kibos and building
workers using the shared Rust engine, and supports Copy JSON and Export JSON.
The universal native plugin supplies the capture backend for NotProton/CrossOver.
It uses ordinary ad-hoc signing; a paid Apple developer account is not required.

## Configure and build

Each build is scoped to one user's Azur Promilia JP Steam shortcut. No personal
AppID, Wine prefix or game-installation path is included in the repository.

Run these commands from the repository root. Start with the tracked
[sample configuration](plugin/target.example.json):

```sh
cp plugin/target.example.json plugin/target.local.json
open -e plugin/target.local.json
```

The sample contains fictional values:

```json
{
  "appId": 424242,
  "winePrefix": "/absolute/path/to/Steam/steamapps/compatdata/424242/pfx",
  "gameImage": "Z:\\Games\\AzurPromilia\\AzurPromiliaJP.exe"
}
```

Replace all three fields before building:

| Field | What to enter |
| --- | --- |
| `appId` | The numeric AppID of your **Azur Promilia JP Steam shortcut**. Use the shortcut AppID, not a process PID or the larger encoded Steam GameID. |
| `winePrefix` | The full macOS path to that shortcut's Wine prefix, ending in `pfx`. The usual location is `$HOME/Library/Application Support/Steam/steamapps/compatdata/<APP_ID>/pfx`; replace `$HOME` with your actual home directory in JSON. |
| `gameImage` | The exact absolute **Windows path to the game** `AzurPromiliaJP.exe` as launched inside Wine. Do not use the launcher executable or a macOS path. |

The Steam `compatdata` folder names provide candidate shortcut AppIDs; confirm the
prefix belongs to Azur Promilia in your NotProton setup. A custom prefix location
must use its actual path. The Windows drive/path must match your Wine drive mapping;
for example, Wine's usual `Z:` mapping exposes native absolute paths. In JSON, write
each Windows backslash as `\\` as shown above. Paths containing spaces are fine.
The configuration does **not** expand `$HOME`, `~` or other environment variables.
The current game-image identity check supports ASCII Windows paths only.

`plugin/target.local.json` is ignored by Git. Do not commit it or share a configured
binary as a generic release: the compiled capture scope contains its target paths.
If you move the game, change its prefix or recreate its shortcut, update the config,
rebuild and reinstall.

Install the Rust targets if your toolchain does not already have them, then build:

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
plugin/build.sh
```

The generated package is `dist/notproton-local/`, containing `AP Capture.app`,
`ap-capture.dylib` and the per-shortcut plugin descriptor. To run the optional fixture
checks before installing:

```sh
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

The generated plugin descriptor sets `apps = <APP_ID>`, so NotProton shows the plugin
only for the matching Azur Promilia JP shortcut. Enable
**Load local inventory capture plugin (<APP_ID>)** in that shortcut's plugin settings,
then launch the game **through that Steam/NotProton shortcut**.
A game started directly from CrossOver will not automatically load this plugin.
Restart the game after replacing the library; an already-running game cannot reload it.

1. Open the game and return to the title screen.
2. Click **Start listener** in AP Capture; the matching game is discovered automatically.
3. Log in and enter the world. The status line counts Kibos as they arrive.
4. Building workers can take a few minutes. Wait for **including all N working at
   buildings** when that status is available.
5. Click **Copy JSON** or **Export JSON**, then **Stop listener**.

The upstream JSON schema and coverage qualifications are preserved. Stop clears
plugin inventory and closes the relayed connection; reconnect before a new capture.
If the game retains that socket at the title screen, restart it before capturing again.

## Troubleshooting

- **Build cannot find `plugin/target.local.json`:** copy the sample and fill in your
  local values first. Do not build with the fictional sample values unchanged.
- **Start listener cannot find the game:** enable the plugin on the configured
  shortcut, launch through Steam/NotProton, and let the actual game process open.
  The launcher alone is intentionally excluded. Check the AppID, prefix and Windows
  game path in your config; rebuild/reinstall after correcting them.
- **No Kibos arrive:** start listening at the title screen, then log in and enter the
  world. Allow a few minutes for building workers. If capture was stopped or a lease
  expired, reconnect or restart the game before starting another capture.
- **JSON buttons are disabled:** no inventory has arrived yet. Follow the login
  sequence above; a running listener alone does not imply Kibo data was received.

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
