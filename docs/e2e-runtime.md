# E2E runtime dependencies

Use [the MoonBit launcher](../tools/e2e.mbtx) for suites, mixed groups and
legacy command-line programs. The launcher owns the single explicit Node
process invocation. Preview and [suite selection](testing.md#run-a-ci-test-group-locally)
work without launching Node. Running the browser tests still needs Node.js
22 or newer, npm, Chrome and the locked [Playwright runtime](../tests/e2e/package-lock.json).

The [Native supervisor](../tools/browser.mbtx) owns process lifetimes, pipes
and same-port restarts. It exposes a small set of commands over a loopback
connection with a fresh token per suite. The [Playwright helper](../tests/e2e/browser/runner.mbt)
uses an isolated request context and serializes cases sharing that supervisor.
MoonBit discovers and reports named async tests. In the browser suites, Playwright scenarios and
the [in-page probe](../tests/e2e/browser/dashboard/probe/main.mbt) target JS.
The [Rescue server](../tests/e2e/rescue-fixture/main.mbt) runs as a native executable.
The remaining explicit Node invocation handles legacy programs, including
the [archive verifier](../tests/e2e/device-archive.mjs), and legacy tests.

## Host tools

The [host module](../tests/e2e/host/moon.mod) uses the Native target and
MoonBit core libraries. Its 47 async tests own the inputs, temporary files,
deadlines and assertions. The image tests use MoonBit SHA-256 and call
OpenSSL to verify signatures against independently constructed payloads.

The [shared MoonBit library](../tests/e2e/host/shared/) implements forwarding
and TCP summaries, HTTPS and step traces, newc parsing and image checks.
Host tests link it directly. The [audit command](../tests/e2e/host/audit/main.mbt)
also runs natively. It exits with 0 for a clean image, 1 for findings and 2
for unreadable or malformed input. Run `bash .github/ci/host-tools.sh` on
Linux to repeat CI's check with Node.js and npm excluded from PATH.

For legacy guest callers the launcher builds the same library as CommonJS.
The remaining JavaScript adapters connect runtime events and file I/O to
that build. Use the launcher from a fresh checkout so it builds the module
before loading the adapters. Generated code stays in the build directory.

## ARM64 guest

The [Native guest test](../tests/e2e/host/guest/dashboard_test.mbt) runs
QEMU directly with the same arguments as [the guest launcher](../tools/run.mbtx).
It checks the serial console, process IDs, HTTP readings and loopback listeners.
It builds the page probe and invokes the [Playwright checks](../tests/e2e/browser/guest/guest_test.mbt)
for each memory profile. Only the browser part of this test uses Node.js.
The [planning tests](../tests/e2e/host/guest/plan_test.mbt) run alongside
Host Tools in CI with Node.js and npm excluded from PATH.

## Routing

Run [Routing](../tests/e2e/host/routing/) with `moon -C tests/e2e/host test routing`.
The archive case uses the shared newc parser and OpenSSL. The missing-disk,
reversed-port and two DHCP identifier cases use the same [Native process
owner](../tests/e2e/host/lab/machine.mbt) as Guest. QEMU stream links use
temporary Unix sockets between guests and a loopback TCP stream to the
independent [Ethernet peer](../tests/e2e/host/routing/peer_test.mbt).
The peer checks OFFER and ACK options, ARP and DNS without a host interface.

The [Native lab](../tests/e2e/host/routing/network_test.mbt) owns QEMU,
temporary disks, serial queues and WAN carrier changes for all nine browser
cases. It checks HTTPS with curl using the generated certificate and computes
the Chrome public key pin with OpenSSL. The [worker checks](../tests/e2e/host/routing/workers_test.mbt)
read PID, memory and route observations from the verification guest.

Only the [Playwright driver](../tests/e2e/browser/routing/) needs Node.js.
Guest and Routing share the [Native launcher](../tests/e2e/host/lab/browser.mbt)
and [Playwright request helper](../tests/e2e/browser/runner.mbt). Commands
use a per-case token on loopback. The launcher serializes requests so that
two operations cannot consume the same guest output.
A [MoonBit page probe](../tests/e2e/browser/routing/probe/feed.mbt) observes
the dashboard's own response stream. Reloads, service repairs and delayed
acknowledgements are checked against that live subscription. Routing no
longer imports the JavaScript fixtures used by other suites.

## Firmware

The [Native tests](../tests/e2e/host/firmware/) share the
[QEMU console](../tests/e2e/host/lab/console.mbt),
[image and HTTPS checks](../tests/e2e/host/lab/image.mbt) and
[packet helpers](../tests/e2e/host/lab/packet.mbt) with Routing.
Native owns the disposable disk, WAN peer, interrupted HTTP and TLS
uploads, reboot checks and memory limits. Only the
[Playwright driver](../tests/e2e/browser/routing/firmware.mbt),
[Web Rescue scenarios](../tests/e2e/browser/routing/rescue.mbt) and
[page probe](../tests/e2e/browser/routing/probe/transfer.mbt) target JS.

MoonBit includes profile-guarded cases in its total. A case outside the
active profile reports why its body was skipped. Use the
[installed job](../.github/ci/installed.sh) and
[guest workflow](../.github/workflows/guest.yml) for the full matrix.

- Set `OPENLEPUS_UPDATE=1` for signed updates and `OPENLEPUS_RECOVERY=1`
  for reset, one-shot Rescue and loader-specific recovery.
- For browser installation use `OPENLEPUS_BROWSER_INSTALL=1` with the
  media-test Direct EFI executable and the matching padded payload.
- Use `OPENLEPUS_LAB_REFERENCE=1` and the separate reference images with
  the `lab-reference` group for isolation, routing and reset.

## Replacement candidates

The table covers the 19 distinct Node built-ins imported by the remaining
test sources at the Dashboard migration. The candidates describe host-side
work on the pinned toolchain. Some require moving ownership from JS to Native.

| Node built-ins | MoonBit candidate | Behavior to verify |
| --- | --- | --- |
| `assert/strict`, `test` | Built-in assertions and `moon test` | Deep equality, per-case diagnostics, filtering, skips, sharding and exit status |
| `timers/promises`, `events` | Async timers, task groups, queues and condition variables | Deadlines, cancellation and event ordering across reconnects |
| `fs`, `fs/promises`, `path`, `os` | `core/async/fs`, `core/path`, `core/env` and platform adapters | Permissions, temporary files, links, atomic publication and platform details |
| `child_process`, `stream`, `readline` | Native `core/async/process`, `core/async/io` and `core/async/stdio` | Partial lines, backpressure, EOF, signal handling and child reaping |
| `net`, `dgram` | Native `core/async/socket` | TCP half-close, UDP peer identity and isolated guest networks |
| `url` | `moonbitstack/moonurl` and `core/path` | File URLs, escaping and origin comparisons |
| `zlib` | `core/async/gzip` and `moonbitstack/moonzip` | CRC32, gzip headers and archive limits |
| `https`, `tls`, `http2` | Native async HTTP/TLS and `moonbitstack/moonhttp/http2` | Independent peer checks, ALPN, stream lifetimes and connection reuse |
| `crypto` | Established core digest and signature libraries, OS randomness and a certificate verifier | Preserve independent X.509, identity and signing checks before moving any fixture |

## Migration order

1. Move remaining guest callers to the shared MoonBit library directly and
   remove their JavaScript adapters as each suite migrates.
2. Migrate network, archive and identity fixtures individually. Retain an
   independent client when the device uses the same protocol implementation.
3. Evaluate the browser driver separately. `openlepus/playwright` loads
   `playwright-core` in the JS runtime. A replacement must cover the browser clock,
   CDP events, browser contexts and page scripts used by the real suites.

To repeat the inventory from the checkout root, run the following command.
It counts direct imports in tracked test files and excludes compiled bundles
and dependencies.

```sh
git grep -h -oE 'node:[a-z_0-9/]+' -- 'tests/*.mjs' | sort | uniq -c
```

## BPI-R3 serial capture

The Native [board fixture](../tests/e2e/host/bpi_r3/board_test.mbt) boots disposable card copies with the shared Lab. It drains UART and emulator diagnostics independently. Each stream retains up to 131072 characters. Readiness checks distinguish boot ROM messages on stderr from guest output on stdout. Failure reports summarize progress and missing markers without dumping the console or card credentials. See [direct test commands](testing.md#run-native-bpi-r3-tests).

Set `OPENLEPUS_BPI_R3_LOG_DIR` to an existing, private absolute directory for per-boot logs. The runner keeps the last 131072 characters from each stream, including consumed prompts, and writes each file with mode 0600. The two files share a random suffix. Keep them out of CI artifacts and version control.

The [LAN peer](../tests/e2e/host/bpi_r3/link_test.mbt) exercises DHCP, ARP and DNS over QEMU streams. The [Playwright scenarios](../tests/e2e/browser/routing/board.mbt) use the existing authenticated lab channel to coordinate reboots. The Native test owns the disk, QEMU, certificate checks and watchdog observations throughout.
