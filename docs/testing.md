# Run the virtual router

Use the [development environment](development.md) on x86-64 Linux. The lab uses QEMU's ARM64 `virt` machine and software emulation. Host access stays on loopback. There is no TAP interface, host routing change or public upstream.

## Build the guests

Install Clang, LLD, llvm-strip, GNU Make, binutils, tar, xz, patch, bc, bison, flex, OpenSSL, libelf and OpenSSL development headers, e2fsprogs and a browser test environment. The [system workflow](../.github/workflows/guest.yml) lists the Ubuntu packages for the lab and firmware builds. First builds download source archives and target packages.

```sh
tools/setup-qemu.sh
JOBS=6 moon run tools/kernel.mbtx
moon run tools/arm64.mbtx -- "$(command -v moon)" guest
moon run tools/lab.mbtx
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
```

- [QEMU setup](../tools/setup-qemu.sh) checks the [package hashes](../tools/qemu.sha256) and installs the emulator under `_build/qemu/`. It leaves the system emulator in place.
- The [kernel build](../tools/kernel.mbtx) checks the Linux archives and builds 6.18.67 with the [virtual board configuration](../platform/boards/virt/linux.config). Reduce `JOBS` on a small host.
- The [cross build](../tools/arm64.mbtx) produces static ARM64 executables and `_build/kernel/initramfs.cpio`. A temporary copy of the SDK core uses the portable WebSocket handshake digest for static linking. The installed SDK stays unchanged.
- The [lab packager](../tools/lab.mbtx) verifies the [target packages](../platform/linux/lab.sha256) and creates separate archives for the router and its peers. Each run replaces the lab credentials and two-day certificate. Stop guests first, then rebuild any dependent [firmware images](firmware.md). Keep the entire `_build/` directory private.

## Open a session

Set the emulator path in the current shell. For a single guest with a read-only dashboard, run the following commands.

```sh
export PATH="$PWD/_build/qemu/bin:$PATH"
moon run tools/virt.mbtx -- 8787 256
```

Visit [the guest dashboard](http://127.0.0.1:8787/). The last argument is guest memory in MiB. The serial console accepts `status`, `restart`, `reboot` and `poweroff`. Stop this guest with `poweroff`.

For the complete lab, keep the same path and start the [three guests](../tools/wired.mbtx).

```sh
openssl x509 -in _build/admin/server.crt -noout -fingerprint -sha256
moon run tools/wired.mbtx -- 9443
```

Wait for a wired DHCP lease, then visit [the local management page](https://127.0.0.1:9443/). Compare the certificate fingerprint with the one printed above before signing in as `admin`. The generated password is in `_build/admin/password`. Type `poweroff` in the router console to stop all three guests. The settings disk at `_build/wired.img` persists between sessions.

```text
Browser on 127.0.0.1:9443
         |
      Client ---- wired LAN ---- Router ---- simulated WAN ---- HTTP origin
                     10.42.0.1/24    192.0.2.2/24               192.0.2.1
                                   |
                          simulated Wi-Fi station
```

The client forwards the browser connection to its current gateway. After a LAN address change, the client renews its lease and the browser still uses the same loopback URL. TLS terminates on the router. Wi-Fi association uses simulated radios in the guest.

## Automated checks

```sh
tools/system-tests.sh --quick
tools/system-tests.sh
```

The quick run executes the [guest checks](../tests/e2e/guest.test.mjs) and [routing checks](../tests/e2e/routing.test.mjs) concurrently. Only the verification guest uses shorter confirmation windows of 15 seconds for wired settings and 6 seconds for Wi-Fi. The full run executes both suites in sequence with the usual 30-second windows. Each checks image hashes before and after the tests and uses temporary disks.

The suites cover 256 and 512 MiB guests, live subscriptions, service and guest restarts, DHCP, DNS, forwarding, management isolation, configuration trials, persistence and operation during an upstream outage. A successful run reports zero failures and unchanged image hashes. Guest serial logs are saved in `_build/kernel/serial/`.

The [system workflow](../.github/workflows/guest.yml) also offers `full_trials`, `clean_kernel` and `compare_qemu`. Comparison uses a second emulator on PATH and the same images in both runs. A clean build bypasses the kernel cache.

## Physical board descriptions

With a local kernel source tree and device tree tools installed, `tools/board-check.sh` compiles and inspects device trees for OpenWrt One, Banana Pi BPI-R3 and BPI-R4. It reports missing or unresolved serial aliases. This checks descriptions only. It does not boot a board, access a physical device or produce a flashable image.
