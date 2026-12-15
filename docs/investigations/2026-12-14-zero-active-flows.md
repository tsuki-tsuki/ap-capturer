# Zero active flows after login

Authenticated read-only status showed enabled=true, relaying=false. The live game
had a nonblocking connected IPv4 UDP socket to port 32001, with a concrete local
interface address. The relay previously accepted only wildcard/loopback local
addresses, so it silently skipped this already-connected socket.

Accept a concrete local address only if the existing peer exactly matches the
eligible game endpoint. Keep the upstream source interface and original visible
local/remote metadata. After reconnecting the game socket to the loopback relay,
refresh the downstream kernel peer filter from the actual local endpoint: Darwin
can change the implicit source address on reconnect. Keeping the previous source
filter instead caused ECONNREFUSED in the regression.

The new preconnected fixture connects before Start using a non-loopback interface.
It verifies a different relay source port at the controlled server, relaying=true,
echo delivery and unchanged exposed addresses. It passes on arm64 and Rosetta
x86_64 alongside scope, authentication, duplicate-FD and Stop regressions.

This validates local transport, not a real-game inventory export. The running game
must restart to load the new library; end-to-end inventory remains to be confirmed.
