# Linux IPv4 echo probe

`probe` performs one numeric IPv4 echo request using a connected Linux ICMP datagram socket. It returns a typed reply with elapsed boot-time milliseconds or `NoReply` after two seconds. Socket, send, receive, truncation and resource-limit errors raise; they do not mean that the peer failed to reply. The adapter verifies the source address, matches the kernel-assigned identifier and closes its socket on completion, error or cancellation.

Interactive probes check for replies every 5 ms. The periodic gateway monitor checks every 50 ms, because its public result reports reachability and whole-second completion time rather than round-trip latency. Both use the same two-second deadline and verification. Their fixed payloads differ so an independent peer can distinguish the two operations. Physical-device power and wakeup costs remain to be measured.

The network controller configures `ping_group_range` to allow group 0 only; a failure to configure it does not block routing. Permission errors are reported rather than requesting raw-socket privilege. The CLI and the controller's gateway observation use this adapter. The Web reads the controller's typed observation; a failed probe remains distinct from a completed probe without a reply. General CLI and Web diagnostic parity remains open.

Unit tests use a disposable descriptor and injected I/O to verify deadlines, limits, failure and cancellation without changing the host network configuration. Real loopback and source checks run when the host permits ping sockets; otherwise the tests verify permission denial is reported. The BPI-R3 guest test independently exercises the real socket and a virtual peer.
