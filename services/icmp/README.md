# Linux IPv4 echo probe

`probe` performs one numeric IPv4 echo request using a connected Linux ICMP datagram socket. It returns a typed reply with elapsed boot-time milliseconds or `NoReply` after two seconds. Socket, send, receive, truncation and resource-limit errors raise; they do not mean that the peer failed to reply. The adapter verifies the source address, matches the kernel-assigned identifier and closes its socket on completion, error or cancellation.

The kernel must permit this process to open a ping socket through `ping_group_range`; a permission error is reported rather than requesting raw-socket privilege. This is an experimental adapter, not yet connected to the CLI or Web. Host loopback tests do not qualify it on the ARM64 device or an independent peer.
