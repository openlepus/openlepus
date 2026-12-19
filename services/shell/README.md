# Native maintenance shell

The service ELF exposes `/sbin/lepus shell`. The login alias lepus-shell, including the login argv name -lepus-shell, selects the same handler. Selecting an entry does not authenticate or grant privileges.

The terminal adapter saves and restores the inherited terminal settings. The editor accepts ASCII commands up to 1024 bytes, retains at most 32 history entries in memory and starts with empty history each session. It supports cursor motion, backspace, line clearing, history navigation and unique command completion. Oversized input is rejected as a whole.

Commands call the shared diagnostic library. No external programs, shell expansion, operators or quoting are accepted. Ctrl+C clears input or cancels a running asynchronous diagnostic. Ctrl+D on an empty line and exit end the session.

This initial implementation has host PTY evidence. UART login wiring, context transfer, crash recovery and ARM64 acceptance are required before adopting the native login program on maintenance images.
