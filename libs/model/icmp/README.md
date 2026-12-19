# IPv4 echo codec

This portable codec builds one bounded ICMP echo request and matches an echo reply by type, code, checksum, identifier, sequence and exact payload. It owns no socket, clock, random source or retry policy. Invalid or unrelated messages are not successful replies.

The Linux adapter must validate the source address and detect truncated datagrams before calling the matcher. It must use the identifier actually placed on the wire: Linux datagram ping sockets may assign one. The adapter also owns bounded timeouts, cancellation and resource cleanup and must distinguish no reply from a failed operation. This codec alone does not implement `ping` or establish reachability.
