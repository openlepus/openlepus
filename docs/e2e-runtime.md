# E2E runtime dependencies

Use [the MoonBit launcher](../tools/e2e.mbtx) for suites, mixed groups and
legacy command-line programs. The launcher owns the single explicit Node
process invocation. Preview and [suite selection](testing.md#run-a-ci-test-group-locally)
work without launching Node. Running the browser tests still needs Node.js
22 or newer, npm, Chrome and the locked [Playwright runtime](../tests/e2e/package-lock.json).

The [shared runner](../tests/e2e/browser/runner.mbt) imports three Node bindings
from `mizchi/js_node`. They use Node's test registry, child processes and
streams. The [Dashboard probe](../tests/e2e/browser/dashboard/probe/main.mbt)
runs in Chrome and uses browser APIs. The [Rescue server](../tests/e2e/rescue-fixture/main.mbt)
runs as a native executable. Neither needs a Node API to serve its role.
The [host adapter](../tests/e2e/browser/host/main.mbt) uses Node process and URL
bindings for version reporting and the existing archive verifier.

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

1. Move pure parsers, assertions and file operations to native tests. Compare
   success and failure outputs with the existing cases.
2. Move process ownership to a native supervisor. Preserve the Manager's
   same-port restart, fixture pipes and cancellation behavior. Validate test
   selection and reporting before dropping the Node test registry.
3. Migrate network, archive and identity fixtures individually. Retain an
   independent client when the device uses the same protocol implementation.
4. Evaluate the browser driver separately. `openlepus/playwright` loads
   `playwright-core` in the JS runtime. Removing the three runner bindings
   alone leaves this dependency. A replacement must cover the browser clock,
   CDP events, browser contexts and page scripts used by the real suites.

To repeat the inventory from the checkout root, run the following command.
It counts direct imports in tracked test files and excludes compiled bundles
and dependencies.

```sh
git grep -h -oE 'node:[a-z_0-9/]+' -- 'tests/*.mjs' | sort | uniq -c
```
