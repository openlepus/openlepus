# Development

Use x86-64 Linux with a C compiler, OpenSSL, Git, curl and a shell. All commands start at the repository root. The host demo reads Linux counters and serves its own UI on loopback. No root privileges or changes to host networking are needed.

## Toolchain

Use MoonBit CLI `0.1.20261207` and compiler `1.0.0-rc2+ca74ebe6d`. The [SDK setup action](../.github/actions/setup-moonbit/action.yml) specifies the archive URLs, digests and core setup for Native and Wasm-GC. Put the SDK's `bin` directory on PATH. A fresh environment needs the Mooncakes registry index and the dependencies in each module manifest.

```sh
moon version --all
moon run tools/demo.mbtx
```

Open the URL printed by the manager. Stop the demo with Ctrl+C. The host only exposes the read-only dashboard. Editing network settings requires the [router lab](testing.md).

## Workspace checks

The [workspace](../moon.work) selects six modules. Native and Wasm-GC share the model. A target-specific build skips modules that do not support that target. The firmware builds its own workspaces as described in [Firmware](firmware.md).

```sh
moon fmt --check
moon fmt --check tools/*.mbtx
for tool in tools/*.mbtx; do
  moon check "$tool" --target native --deny-warn
done
moon check --target native --deny-warn
moon check --target wasm-gc --deny-warn
moon test --target native --deny-warn
moon test --target wasm-gc --deny-warn
moon build apps/manager apps/manager/fixture apps/init apps/network apps/manager/guest --target native --deny-warn
moon build apps/dashboard --target wasm-gc --deny-warn
```

Review changes to `pkg.generated.mbti` after checking both targets. The compiler generates these interfaces. Keep platform-specific imports out of the shared model.

## Browser checks

Install Node.js, npm and the stable Chrome channel, then run the commands below after building the manager and dashboard. The browser dependency is pinned in the [lockfile](../tests/e2e/package-lock.json). The tests start and stop their own services on loopback.

```sh
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
node --test tests/e2e/dashboard.test.mjs
```

The [fixture](../apps/manager/fixture/main.mbt) uses a synthetic host with a fixed uptime and memory sample. It exercises the same manager as the demo. Use it when working on layout or protocol changes without exposing your host's readings.

## Visual assets

The [brand directory](../assets/brand/) holds the SVG masters. The dashboard and pre-boot renderer both load the compact [WebP symbol](../apps/dashboard/public/mark.webp). Keep the mark legible on both themes. All runtime assets must work offline.
