# Plugin blocks Steam launch: startup crash

## Observation and root cause

The first Steam launch with the local capture library enabled exited139 after one second.
The macOS Wine crash report showed EXC_BAD_ACCESS/SIGSEGV in the
plugin's game-identity check, called from bind_image through plugin-host watch_image
while dyld was loading Wine's native ntdll. Wine had not initialized its thread/PEB
state yet. NtCurrentTeb returned a non-null unreadable bootstrap value; the plugin
incorrectly dereferenced it directly at+0x60.

The original fixtures initialized a valid TEB/PEB before loading the plugin, so they
missed this real startup ordering. This was a plugin bug, not a missing privilege or
paid signing problem.

## Reproduction

- New unready-thread fixture returns an invalid TEB during the image callback, then
  exposes valid identity after bootstrap. Before the fix it reproduced SIGSEGV139.
- Actual installed Rosetta Wine --version, without the library: exit0.
- The same read-only --version query with the original production library: SIGSEGV.
  It exits before starting a Windows application or initializing a prefix.

## Fix and verification

The identity reader now uses bounded, checked reads of its own process memory for the
Wine bootstrap pointer chain and UNICODE_STRING, and rejects unreadable/incomplete
state as not ready. It retries on later Wine socket calls instead of caching approval
or dereferencing uninitialized pointers. All app-ID, exact-image, prefix and endpoint
restrictions remain unchanged.

- The unready-then-ready regression passes on arm64 and Rosetta.
- Existing arm64/Rosetta scoped socket, duplicate-view, short-buffer, unrelated-traffic,
  and stop/lifecycle tests pass.
- Actual Rosetta Wine --version succeeds with the corrected library observed loading.
- The arm64 loader ignores DYLD injection for --version; that query does not establish
  real FEX late-load compatibility. Its npload fixture tests pass separately.
- The production plugin still passes the native Swift authenticated IPC Start/Stop test.
- Corrected universal library rebuilt, ad-hoc signature verified and reinstalled locally.
- A fresh Steam launch loaded the capture plugin and produced persistent
  AZUPRO_JP_Gamelauncher processes instead of the prior immediate exit139.

The game itself still needs its normal launch/login and inventory-export validation.
No capture was started during diagnosis, no game files or global Steam settings were
changed, and the installed old library was temporarily disabled only until the fixed
build passed verification.
