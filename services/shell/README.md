# Native maintenance shell

The maintenance service ELF exposes the transitional `/sbin/lepus shell` entry. The hard-link command `/bin/lsh`, including the login argv name `-lsh`, selects the same handler. Selecting an entry does not authenticate or grant privileges. The production hardware image uses a separately built service ELF without this shell or its maintenance catalog, even if a caller forges `argv[0]`; each image still contains one shared ELF for its OpenLepus service roles.

The terminal adapter saves and restores the inherited terminal settings. The editor accepts ASCII commands up to 1024 bytes, retains at most 32 history entries in memory and starts with empty history each session. It supports cursor motion, backspace, line clearing, history navigation and unique command completion. Oversized input is rejected as a whole.

Commands call generated adapters to shared diagnostic capabilities. Their command metadata also supplies completion, so adding a shell-enabled diagnostic does not require a separate completion list. No external programs, shell expansion, operators or quoting are accepted. Ctrl+C clears input or cancels a running asynchronous diagnostic. Ctrl+D on an empty line and exit end the session.

Host PTY checks cover the command session. The optional native UART image has an automated login test. Inspect its current ARM64 results before qualification. Crash recovery and physical-board acceptance remain separate checks.

## Transitional UART image

Build the device archive with `moon run tools/image.mbtx -- device --hardware --native-shell`, then package the matching BPI-R3 card with `moon run tools/image.mbtx -- bpi-r3 --hardware MAC_FILE --native-shell`. The private archive and credentials are written to `device-hardware-native-shell`, and the card image to `bpi-r3/hardware-native-shell-disk`. These are separate from the legacy serial-rescue outputs.

The native variant sets the account login program to `/bin/lsh`, a hard link to `/sbin/lepus`. PID 1 launches getty directly. The image omits the intermediate sh and serial-rescue script. BusyBox supplies getty and login until DEV3.2 replaces them. Getty transfers to a short-lived entry in the same ELF that disables terminal echo before executing BusyBox login; no prompt is emitted before echo is disabled. Username and password input are therefore both hidden during this transitional login. BusyBox login still authenticates and directly executes the account shell after success. Public images retain log-only UART.

PID 1 publishes a root-readable file containing only the router role, service profile, LAN and WAN names and the boot-session identifier. The native shell imports that bounded context after login resets the environment. This file contains no authentication material and does not grant privileges. Diagnostic commands remain read-only. Exit ends the session and PID 1 restores getty, requiring authentication again.
