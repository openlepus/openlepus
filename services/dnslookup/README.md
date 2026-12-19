# Linux DNS lookup adapter

`lookup` performs one A or AAAA question against an explicit numeric IPv4 resolver and port. It obtains a fresh transaction ID from the system random source, uses a connected UDP socket and validates the question and response through the portable DNS model. A validated truncated response triggers one TCP exchange with DNS length framing. The three-second deadline covers the entire operation, including TCP; unrelated UDP replies are limited to 64. Sockets close on completion, timeout, error and cancellation.

The result distinguishes an answer, including DNS response codes and typed records, from timeout. Socket, entropy and malformed TCP errors are reported as errors. This adapter does not choose a resolver, format command output or expose a Web endpoint. Local tests use isolated loopback peers; ARM64, device resolver selection and independent network peer validation remain open.
