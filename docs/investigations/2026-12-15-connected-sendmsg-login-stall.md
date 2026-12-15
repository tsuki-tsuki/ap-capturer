# Login stalls while capture is listening

The live game had redirected UDP sockets, but login stalled and authenticated
status timed out. A thread sample showed the send hook on a deep repeating Wine
exception/syscall stack, with the relay and controller waiting on its mutex. That
sample alone did not establish a failing process-information API.

A minimal Windows Winsock client under the actual installed Rosetta Wine runner,
using a separate temporary prefix and local-only UDP echo server, reproduced the
stall without the game or its protocol. Test-only syscall return instrumentation
showed sendmsg repeatedly returning -1, errno 56 (EISCONN). The incoming msghdr had
msg_name=NULL. The capture hook replaced it with a destination even though the
socket had already been connected to the relay. Darwin rejects that operation.

Preserve a null msg_name on connected sends. Replace explicit destinations only
when the caller supplied one. Endpoint admission, AppID, image/prefix checks,
authentication and traffic restrictions are unchanged.

The non-loopback preconnected regression now uses sendmsg with a null destination:
it failed with errno 56 before the change and passes afterward on arm64 and
Rosetta x86_64. Existing scope, duplicate-FD, Stop and metadata tests also pass.
The controlled actual-Wine test completed eight sends and eight echoed replies
with relaying=true, compared with the pre-fix hang. Its reusable harness is
plugin/tests/wine-udp.py; test-only scope changes are compiled in an isolated copy.
No production policy override is introduced.

This confirms the transport regression is fixed. Real-game login and inventory
export still require a restarted game using the updated plugin.
