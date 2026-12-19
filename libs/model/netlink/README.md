# Bounded Netlink dump

This portable experimental boundary wraps the MIT-licensed `Magic486/moonnetlink` 0.2.0 wire, route and dump tracker packages. The adapter must determine that a datagram came from the kernel and whether recvmsg truncated it. The boundary limits each datagram to 64 KiB and a transaction to 128 datagrams, 1 MiB and 4096 decoded messages. An invalid input permanently invalidates the transaction. Interrupted or incomplete dumps cannot produce a result.

This package has no I/O or clock. The Linux adapter enforces timeouts, cancellation, sender validation and resource ownership, and retries an explicitly interrupted dump twice with fresh transactions. Further device qualification includes independent Linux interoperability, image and memory cost and third-party notices. These tests do not qualify the external Linux transport.
