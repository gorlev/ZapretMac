# Changes to zapret's sources

The files here are zapret at the commit in `COMMIT`, plus the changes below. Bring them along when you update them.
The places are marked `ZapretMac:` in the code. `tools/tpws-test.py` tests it.

## Retry with desync (`tpws_conn.c`, `tpws_conn.h`, `tamper.c`, `tamper.h`)

With `--hostlist-auto`, tpws counts a failure only when the server resets the connection or the client gives up,
and adds a site after three. On Linux, nfqws sees retransmitted packets and notices sooner. A proxy does not see packets.

So tpws keeps the first TLS request of a site that is in no list. If the server resets or closes the connection,
or sends nothing for 0.2 seconds (longer on slow connections), tpws connects again and sends
the same request with desync. A silent first connection stays open beside the second, and the one that replies first is used.
So a site that is only slow is not added, and still opens if the strategy breaks it. The client only waits a little longer. If a TLS handshake comes back, the site is blocked and goes
into the automatic list at once. If not, the failure counts as before. Excluded sites and plain HTTP are not retried.

## The port passes from root to the user (`tpws.c`)

macOS refuses a port to a program while a socket of another user is left on it, even a closed connection that
waits out its 30 seconds. Transparent mode runs tpws as root and the system proxy runs it as the user, on the same port.
`SO_REUSESHAREUID` on the listening socket lifts that; accepted connections inherit it. Two can still not listen at once.
