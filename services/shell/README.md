# Native maintenance shell

The maintenance service ELF exposes the transitional `/sbin/lepus shell` entry. The hard-link command `/bin/lsh`, including the login argv name `-lsh`, selects the same handler. Selecting an entry does not authenticate or grant privileges. The production hardware image uses a separately built service ELF without this shell or its maintenance catalog, even if a caller forges `argv[0]`; each image still contains one shared ELF for its OpenLepus service roles.

The terminal adapter saves and restores the inherited terminal settings. The editor accepts ASCII commands up to 1024 bytes, retains at most 32 history entries in memory and starts with empty history each session. It supports cursor motion, backspace, line clearing, history navigation and unique command completion. Oversized input is rejected as a whole.

Commands call generated adapters to shared diagnostic capabilities. Their command metadata also supplies completion, so adding a shell-enabled diagnostic does not require a separate completion list. No external programs, shell expansion, operators or quoting are accepted. Ctrl+C clears input or cancels a running asynchronous diagnostic. Ctrl+D on an empty line and exit end the session.

Host tests cover editing and authentication state. The optional native UART image has automated login and process-restart tests. Inspect their current ARM64 results before qualification. Physical-board acceptance remains separate.

## Maintenance UART image

Build the device archive with `moon run tools/image.mbtx -- device --hardware --native-shell`, then package the matching BPI-R3 card with `moon run tools/image.mbtx -- bpi-r3 --hardware MAC_FILE --native-shell`. The private archive and credentials are written to `device-hardware-native-shell`, and the card image to `bpi-r3/hardware-native-shell-disk`. These are separate from the legacy serial-rescue outputs.

On the opt-in native profile, PID 1 starts `/bin/lsh` directly as a separate process. The process takes control of the UART and disables echo. Press Enter to display the login prompt; it validates the build-specific maintenance credential before opening a shell session. The image contains a root-only credential record; the private password is emitted separately with the image artifacts. Failed authentication is delayed, input is bounded, and an idle session ends after 15 minutes. Missing or invalid credential files fail closed. Public images retain log-only UART. Other device components can still depend on BusyBox until P2 is complete.

PID 1 publishes a root-readable file containing only the router role, service profile, LAN and WAN names and the boot-session identifier. The native shell imports that bounded context after authentication. This file contains no authentication material and does not grant privileges. Diagnostic commands remain read-only. Exit ends the session and PID 1 restarts the maintenance process, requiring authentication again.

## Qualify the full idle window

After preparing the private native-shell card and the pinned BPI-R3 emulator, run the long idle check separately from the ordinary UART suite:

```sh
node --test tests/e2e/bpi-r3-native-idle.test.mjs
```

The test keeps the actual 15-minute image deadline and leaves the UART untouched while checking authenticated Web access once per minute. It records device uptime and host elapsed time separately, rejects premature expiry or login-process replacement, waits for the idle message, then checks failed and successful authentication in the new session. Whole-second device readings allow one second of rounding. Neither clock nor the guest deadline is changed. Allow up to 18 minutes including startup and failure margins. This is disposable QEMU media evidence; physical UART acceptance remains separate.
