# Run the virtual router

Set up the [pinned MoonBit nightly](development.md#moonbit-nightly) on x86-64 Linux before building the guests. The daily lab uses QEMU's ARM64 `virt` machine. The [BPI-R3 tests](#install-the-bpi-r3-emulator) exercise a separate MT7986 machine. Both use software emulation. Host access stays on loopback. There is no TAP interface, host routing change or public upstream.

## Run a CI test group locally

Use [the E2E runner](../tools/e2e.mbtx) from the checkout root. Preview prints
the planned arguments without starting a test. For example, run the host
selection tests or inspect the first shard of the installed group.

```sh
moon run tools/e2e.mbtx -- guest-plan
moon run tools/e2e.mbtx -- --preview installed --test-shard=1/2
moon run tools/e2e.mbtx -- --timeout-ms 30000 guest-plan
```

Choose a registered suite or group. Preview lists the Moon commands without
building. The optional deadline covers the whole group. For case selection
use a quoted MoonBit glob, for example
`moon run tools/e2e.mbtx -- rescue-subscription --filter "*snapshot zh-CN"`.
The old `--test-name-pattern=TEXT` spelling supports substring selection for
migrated cases. Use MoonBit globs for wildcard matching.

Run all 47 [host tool tests](../tests/e2e/host/) with
`moon run tools/e2e.mbtx -- host-tools`. To run a single case, use
`moon run tools/e2e.mbtx -- image-tools --filter "sign *"`.
The suite uses MoonBit Native on Linux. It needs GNU cpio, OpenSSL and the
project toolchain. It runs without Node.js, npm, Chrome, Playwright or a
guest image. Run `bash .github/ci/host-tools.sh` to check the full suite
with a restricted PATH as in CI.

The [Guest tests](../tests/e2e/host/guest/) also run directly with MoonBit.
The first command checks CI selection and process cleanup using Bash and jq.
The second boots both memory profiles and needs the guest kernel, initramfs,
QEMU on PATH and the [browser dependencies](development.md#browser-checks).
Use the same build directory as the image build.

```sh
moon -C tests/e2e/host test guest/plan_test.mbt
moon -C tests/e2e/host test guest/dashboard_test.mbt
```

Run `moon -C tests/e2e/host test guest` for both or add `--filter 'ARM64*'`
to select the dashboard case. The root workspace excludes this independent
module. The unified runner maps `guest-plan` and `guest` to these tests.
`guest-quick` runs the Guest dashboard and Routing packages concurrently.

The [Routing package](../tests/e2e/host/routing/) registers 14 Native tests.
After [building the guests](#build-the-guests), put the selected QEMU on
PATH. Use the same build directory for packaging and tests.

```sh
moon -C tests/e2e/host test routing
moon -C tests/e2e/host test routing --filter '*answers DHCP*'
moon -C tests/e2e/host test routing/{archive,wired,lease,peer}_test.mbt
```

The last command selects five cases without a browser or Node.js. Nine
cases also run [browser scenarios](../tests/e2e/browser/routing/) and need
Chrome, Node.js and the locked Playwright runtime. Install curl, OpenSSL and
mkfs.ext4 for the Native lab. The Native driver builds
their dependencies. Use `routing`, `native-routing` or `storage` with the
unified runner to repeat CI groups. The `native-routing` name refers to
the service provider profile and includes browser checks.

[Firmware](../tests/e2e/host/firmware/) registers 20 Native tests across
several image profiles. Build the matching factory and test-2 images, set
`OPENLEPUS_EFI` to the QEMU firmware and put QEMU on PATH as in the
[installed job](../.github/ci/installed.sh). Set `OPENLEPUS_DIRECT_EFI` to
the Direct EFI executable for that profile. Leave it unset for ordinary EFI.
Use disposable images and install debugfs from e2fsprogs.

```sh
OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 moon -C tests/e2e/host test firmware/board_test.mbt firmware/image_test.mbt firmware/rescue_test.mbt firmware/transfer_test.mbt
moon -C tests/e2e/host test firmware --filter '*third NIC*'
moon -C tests/e2e/host test firmware/image_test.mbt
```

The last command checks images without running Chrome or Node.js. The
`firmware` runner entry uses the same Native package. The `installed` group
runs Firmware (shard 1/2) alongside the Native Fallback suite
(shard 2/2). See the [profile selection rules](e2e-runtime.md#firmware)
before interpreting the test count.

The launcher also runs standalone programs such as `prepare-layouts`,
`audit-image`, `bpi-r3-trace` and `bench-run`. It passes their arguments after
the script name and preserves standard input. See the
[runtime guide](e2e-runtime.md) for the current runtime boundary.

To migrate another browser suite, add a package of named `async test` cases
under [tests/e2e/browser](../tests/e2e/browser/). Follow the
[Rescue example](../tests/e2e/browser/rescue-subscription/rescue_test.mbt)
and its [test imports](../tests/e2e/browser/rescue-subscription/moon.pkg).
Use [the shared Playwright helper](../tests/e2e/browser/runner.mbt) for
per-case timeouts and cleanup. Register the build steps in the launcher and
the permitted fixture operations in the [Native supervisor](../tools/browser.mbtx).

The supervisor waits for a loopback URL and retains the Manager port across
`stop()` and `restart()`. The [Dashboard suite](../tests/e2e/browser/dashboard/dashboard_test.mbt)
also builds a [MoonBit probe](../tests/e2e/browser/dashboard/probe/main.mbt)
for Chrome. Run `moon run tools/e2e.mbtx -- dashboard-feed` to include the
independent subscription tests.

| Workload | Groups |
| --- | --- |
| Host and build contracts | `host-tools`, `guest-plan`, `bench`, `model-imports`, `entry` |
| Chrome and subscriptions | `dashboard-feed`, `rescue-subscription`, `browser` |
| LAN and storage | `leases`, `reservations`, `native-routing`, `storage`, `providers` |
| Firmware and board | `firmware`, `installed`, `lab-reference`, `dedicated-rescue`, `media-probe`, `board` |

Keep the same build directory, firmware, QEMU path and profile variables as
the corresponding [host](../.github/workflows/ci.yml) or
[guest](../.github/workflows/guest.yml) step. The
[LAN](../.github/ci/lan.sh) and [installed](../.github/ci/installed.sh)
scripts select profiles and order the builds. The existing
[guest and probe plans](../tools/run.mbtx) coordinate their own fixtures.

## Native network and service checks

[Routing](../tests/e2e/host/routing/) and [BPI-R3](../tests/e2e/host/bpi_r3/) share the [network test library](../tests/e2e/host/network/). Its packet tests use only loopback. The [service checks](../tests/e2e/host/services/) read the selected `OPENLEPUS_BUILD_DIR` or the default `_build` directory. Run the entry checks after building the four LLVM provider binaries. The model checks need both package graphs from `moon check --target llvm,wasm-gc` in the same build directory.

Run the [LAN tests](../tests/e2e/host/lan/) with `OPENLEPUS_SERVICES=native moon -C tests/e2e/host test lan/lan_scope_test.mbt` after building the DHCP client fixture, wired and admin routers, service overlays and lab client. The loopback DNS tests use the LLVM build of `apps/network/dnsfixture` or the executable selected by `OPENLEPUS_DNS_FIXTURE`. Use a virt kernel with `CONFIG_BRIDGE=y` for the shared LAN case. Browser cases also need the Playwright setup. To run the packet and disk cases on a PATH without Node.js, use the following selection.

```sh
OPENLEPUS_SERVICES=native moon -C tests/e2e/host test \
  lan/lease_recovery_test.mbt lan/dhcp_delivery_test.mbt \
  lan/dhcpclient_test.mbt lan/dns_transport_test.mbt --deny-warn
```

```sh
moon -C tests/e2e/host test network --deny-warn
moon -C tests/e2e/host test services/production_entry_test.mbt services/maintenance_entry_test.mbt
moon -C tests/e2e/host test services/model_imports_test.mbt
```

The netlink fixture needs the ARM64 kernel, its initramfs builder and the netlink fixture binary. The service probe defaults to Linux with the lab archive. For firmware profiles, use the probe builds below and set `OPENLEPUS_PROBE_TARGET` and `OPENLEPUS_RESCUE_FIRMWARE`. The restart test also needs the device image and certificate, maintenance executable, Clang with LLD and the Chrome test dependencies. It runs the independent census on a private copy of the guest image.

```sh
moon -C tests/e2e/host test services/netlink_mutation_test.mbt
moon -C tests/e2e/host test services/service_probe_test.mbt
moon -C tests/e2e/host test services/service_restart_test.mbt
```

## Refactoring tests

Review tests when an owner or boundary changes. Start from the failure a user would notice. Identify the inputs, the independent observation and the layer that can detect the defect.

- Merge cases that exercise the same rule with the same failure semantics. Use data rows for boundary values and keep a name for each failure. Split a long scenario when one failure hides independent checks. Keep a complete sequence when history causes the defect.
- Rewrite checks tied to obsolete helpers, process names or page text against the surviving contract. A published command, an executable's inode, a protocol byte and a platform refusal can themselves be contracts. Keep an independent expected result. Calling the production decision to compute it would hide a shared bug.
- Replay the failing input before and after migration. For each retired assertion, identify its replacement in the review. Keep a small regression case for a discovered defect, even when a proof covers part of it. Preserve useful property generators, fuzz seeds, malformed packets, arithmetic boundaries and sequences of late or repeated events.

For example, test lease expiry at an exact timestamp in the core. Use an independent LAN peer to check actual replies and recovery after restart. Check snapshot delivery and reconnect separately. A missing serial milestone or stale Web view needs its own diagnosis even when the peer succeeds. Keep one integrated recovery path across those layers. Exercise resource selection and fallback on representative messages without repeating the network scenario for each locale.

## Build the guests

The paths below use the [default build directory](development.md#build-directory) `_build/`. If you followed the nightly setup, read `_build/` as `$OPENLEPUS_BUILD_DIR/` and keep that variable set for both builds and tests.

Install Clang, LLD, the LLVM tools including `llvm-ar` and `llvm-strip`, GNU Make, binutils, GNU cpio, GNU tar, xz, patch, bc, bison, flex, OpenSSL, libelf and OpenSSL development headers, e2fsprogs and a browser test environment. The [system workflow](../.github/workflows/guest.yml) uses LLVM 18 and lists the Ubuntu packages for the lab and firmware builds. First builds download source archives and target packages.

```sh
moon run tools/build.mbtx -- qemu
JOBS=6 moon run tools/build.mbtx -- kernel
moon run tools/build.mbtx -- arm64 guest
moon run tools/image.mbtx -- lab
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
```

- [QEMU setup](../tools/build.mbtx) checks the [package hashes](../tools/qemu.sha256) and installs the emulator under `_build/qemu/`. It leaves the system emulator in place.
- The [kernel build](../tools/build.mbtx) checks the Linux archives and builds 6.18.67 with the [virtual board configuration](../platform/boards/virt/linux.config). Reduce `JOBS` on a small host.
- The [cross build](../tools/build.mbtx) produces static ARM64 executables, a release Wasm-GC dashboard, [pre-rendered guest pages](../apps/manager/build_pages/) and `_build/kernel/initramfs.cpio`. The guest build includes the device programs and the comparison fixtures. Use `arm64 device` for the device programs alone and `arm64 ntp` for the standalone clock test. A temporary copy of the SDK core enables `raw_fd` for the LLVM target. The installed SDK stays unchanged.
- The [packager](../tools/image.mbtx) verifies the [target packages](../platform/linux/lab.sha256) and builds both router profiles and the peer archive. Each build replaces the two independent test identities and two-day certificates. Stop guests first, then rebuild any dependent [firmware images](firmware.md). Keep the entire build directory private.

## NTP correction and independent client

After [building the guests](#build-the-guests), run the isolated clock test with the same pinned SDK and build directory:

```sh
moon run tools/build.mbtx -- arm64 ntp
moon run tools/run.mbtx -- ntp
```

The [fixture](../tests/ntp/) boots the standalone observer `lepus-ntpd` and a separate `ntp-fixture` in a disposable ARM64 `virt` guest with no network adapter. The observer must probe the reference while its clock offset stays stable and UDP 123 remains available on the LAN address. The test then replaces it with the fixture, which links the slew adapter and runs the same daemon with LAN replies enabled. Distinct guest-local UDP addresses represent the upstream and LAN listener. A reference server with its own wire codec anchors time to `CLOCK_MONOTONIC_RAW`, which is unaffected by the system clock's slew. It injects a positive offset and then a negative offset. The test measures the actual realtime clock against that reference and requires convergence within 2 ms, while the daemon's own 1 ms eligibility policy remains unchanged. It waits for actual convergence rather than treating the first eligible reply as proof. Every received reply must advertise a root-distance uncertainty that covers the measured clock error, including the fixture's sampling uncertainty.

A separate BusyBox 1.37.0 NTP client from the [pinned lab package](../platform/linux/lab.sha256) queries the listener in watch mode (`ntpd -w -p 10.42.0.1`). It must report a valid stratum-3 reply after each convergence. Watch mode avoids introducing a second clock writer. The fixture also independently checks origin, timestamps, reference identity, stratum and dispersion. It requires silence before synchronization and after source revocation, and confirms that a 500 ms offset neither authorizes LAN service nor steps the clock.

The serial evidence is saved to `ntp-test.log` in the build directory. Require both slew results, the BusyBox responses and `NTPTEST PASS`. The `native` and `all` GitHub Actions suites run this case and retain the log. This verifies clock correction and UDP interoperability inside the guest. It does not establish cross-guest delivery, interface filtering, DHCP option 42 discovery, absolute UTC accuracy, invalid-date bootstrap or physical oscillator drift. Those remain separate acceptance criteria. The host clock is never adjusted.

## Install the BPI-R3 emulator

The [release manifest](../platform/boards/bpi-r3/qemu.sha256) pins the Linux x86-64 runtime from [OpenLepus Emulator v0.3.0](https://github.com/openlepus/emulator/releases/tag/v0.3.0) and its SHA-256 digest. On Ubuntu 24.04, install curl, GNU tar, gzip, coreutils, `libatomic1`, `libfdt1`, `libglib2.0-0t64`, `libslirp0` and `zlib1g`. The `virt` tests use a separate QEMU installation.

```sh
moon run tools/build.mbtx -- qemu bpi-r3
build_dir=$(moon run tools/build.mbtx -- root)
"$build_dir/bpi-r3/qemu/qemu-system-aarch64" -machine help | grep '^mt7986-router '
```

The installer verifies the archive in `bpi-r3/qemu/` on every run, including cache hits. It checks the extracted executable against the bundled checksum and probes MT7986 storage support before replacing the installed copy. If the archive fails verification, remove the named archive and rerun the installer. The SD boot path requires `flash-type=sd`. The eMMC path also uses `-drive if=sd` but expects a different boot header and partition map.

To roll back a release, restore the previous reviewed runtime URL and digest together, rerun the installer and repeat the tests below. For this first release, use the [integrated build before this change](https://github.com/openlepus/openlepus/tree/8796164262f3c7f3e883c126bc4970726b6dd498) in a separate checkout with a fresh `OPENLEPUS_BUILD_DIR` and follow its testing guide.

### Boot from a virtual microSD card

Install the Linux and browser prerequisites above, `gdisk`, `gzip` and the device tree compiler with `fdtoverlay`, `fdtget` and `fdtput`. Use a private build directory. Keep `OPENLEPUS_SERVICES`, `OPENLEPUS_EFI` and `OPENLEPUS_DIRECT_EFI` unset.

```sh
moon run tools/build.mbtx -- --jobs 6 kernel bpi-r3
moon run tools/build.mbtx -- --jobs 5 arm64 device
moon run tools/image.mbtx -- device
moon run tools/image.mbtx -- bpi-r3
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
moon run tools/e2e.mbtx -- board
```

The kernel build applies the Linux 6.18.67 BPI-R3 SD overlay to its base tree. The image tool supplies fixed lab MAC addresses for the two GMACs, WAN and LAN0. It verifies the [OpenWrt 25.12.6 SD download](../platform/boards/bpi-r3/firmware.sha256) for BL2 and the [OpenLepus U-Boot release](../platform/boards/bpi-r3/openlepus-uboot.sha256) for the FIP. All BPI-R3 QEMU cards share this FIP. The physical SD image uses the OpenWrt FIP. The 4 GiB sparse card retains the first seven partition descriptors. Its production partition holds the OpenLepus kernel, compressed initramfs and DTB, with an additional 32 MiB ext4 state partition at `mmcblk0p8`. The recovery and installer partitions are empty.

The [test driver](../tests/e2e/host/bpi_r3/board_test.mbt) boots a private copy of `bpi-r3/disk/sd.img` with four CPUs and 2 GiB RAM. The card carries two CRC-protected copies of the U-Boot environment in partition 2. Its default menu entry reads the three payloads from SD and runs `booti` automatically. Ordinary card tests only observe serial output. Expected milestones include single-stage watchdog activation, `init: ready pid=1` and `routing ready wan=wan lan=lan0`. The tests use loopback streams and loopback HTTPS.

The SD device tree maps switch ports 0–4 to WAN and LAN0–LAN3. The LAN test attaches all five ports, rejects unconnected QEMU backends and checks that LAN1–LAN3 accept separate connections. It verifies Linux services and routing only through WAN and LAN0. Forwarding through LAN1–LAN3 and between LAN ports under Linux remains unverified.

The [offline test](../tests/e2e/host/bpi_r3/dashboard_test.mbt) opens the HTTPS dashboard with WAN disconnected. The [LAN test](../tests/e2e/host/bpi_r3/lan_test.mbt) exercises a separate DHCP client, local lease names, DNS forwarding, NAT, loss of the upstream and cold restart. It compares the observed lease to the dashboard, confirms a DHCP pool change over the live feed and checks that the setting survives another restart. Repeat both image commands together for a fresh identity and empty state. Keep the device directory, virtual disk and setup card private.

This test establishes automatic boot on the emulator. It does not establish boot on a physical board, the physical port order, wireless operation, Web Rescue or eMMC installation. Use the generated image only with the emulator.

For a physical board, prepare the separate [hardware TF image and setup card](bpi-r3-hardware.md). Its independent provisioning can be exercised with the same emulator tests before writing removable media.

### Run Native BPI-R3 tests

Run the serial capture tests without a guest image. For boot tests, install the emulator above and build the kernel and disk for the selected profile under the same `OPENLEPUS_BUILD_DIR`. The second command uses the hardware native maintenance image. Select individual files to avoid running the long idle qualification or tests requiring other images.

```sh
moon -C tests/e2e/host test bpi_r3/serial_test.mbt
moon -C tests/e2e/host test bpi_r3/native_shell_test.mbt --filter "*manager crash*"
```

For a complete run, build all profiles from the [guest workflow](../.github/workflows/guest.yml) and run `moon -C tests/e2e/host test bpi_r3` with `OPENLEPUS_BPI_R3_TARGET` unset. The default package run includes a real 15-minute idle interval. To select the hardware dashboard and LAN tests, set `OPENLEPUS_BPI_R3_TARGET=hardware` and select `bpi_r3/dashboard_test.mbt` and `bpi_r3/lan_test.mbt`. The [TF operations](../tests/e2e/host/bpi_r3/operations_test.mbt) need the TF-local disk. Only scenarios that drive Chrome require the Playwright dependencies.

### Verify Rescue on the same virtual TF card

The [same-card fallback case](../tests/e2e/host/bpi_r3/rescue_test.mbt), tracked in [#180](https://github.com/openlepus/openlepus/issues/180), verifies the combined Linux and read-only Rescue image in the BPI-R3 emulator. It does not qualify physical hardware recovery.

After building the BPI-R3 Linux image and installing the emulator above, run:

```sh
moon run tools/firmware.mbtx -- rescue --efi-only
moon run tools/image.mbtx -- bpi-r3 --rescue
OPENLEPUS_BPI_R3_TARGET=rescue moon run tools/e2e.mbtx -- bpi-r3
OPENLEPUS_BPI_R3_TARGET=rescue moon run tools/e2e.mbtx -- bpi-r3-rescue
```

The EFI-only build uses the existing read-only Rescue payload without compiling another U-Boot. The isolated `bpi-r3/rescue-disk/sd.img` keeps the same GPT and adds the EFI executable at 12 MiB and a separate Rescue DTB at 20 MiB within recovery partition 5. The normal Linux payload and state partition retain their positions. The default emulator and hardware images are unchanged. Do not write this experiment to physical media.

For the local TF profile, keep the same read-only EFI build and run the following in the isolated emulator workspace.

```sh
moon run tools/image.mbtx -- device --tf-local
moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue
OPENLEPUS_BPI_R3_TARGET=tf-local-rescue moon run tools/e2e.mbtx -- bpi-r3-rescue
```

This creates `bpi-r3/tf-local-rescue-disk/sd.img` separately from the regular `tf-local-disk`. It uses the reference OpenWrt SD BL2 and FIP, the local TF initramfs and a fresh identity marker. Both device trees omit the lab MAC overrides. The damaged-kernel case runs before Linux initializes the card. The manual case first boots Linux and verifies HTTPS, then checks the entire initialized card across Rescue and the device ID and TLS certificate after returning to Linux.

The QEMU Rescue images offer a three-second startup menu. With an intact card, press Down then Enter on the emulated serial console to select **Web Rescue (read only)**. Leaving the menu alone selects Linux. The manual test checks the read-only responses and the whole card digest, then boots the same card without input through wired network readiness.

The healthy control must boot Linux and serve its matching dashboard. The fault case changes the ARM64 Image magic in a private copy, then expects U-Boot to load and execute Rescue from that same SD device without serial input or another boot disk. It requires real HTTP responses in both locales and the diagnostics assets, rejects installation, and compares the entire card before and after Rescue. This tests a failure that returns control to U-Boot. A hang after the kernel starts requires separate recovery logic.

The pinned SD U-Boot does not expose EFI RNG to this payload. The native entropy adapter reports failure to callers rather than terminating the application. The pinned core's ordinary hash-table initialization handles that failure; `env.rand` returns `None` when secure bytes are unavailable. No entropy bytes or successful RNG result are fabricated. Features requiring secure randomness must reject unavailability or provide a validated entropy source.

The BPI-R3 CI job runs the manual, automatic and healthy cases alongside the usual Linux and hardware-provisioning checks, reusing the pinned emulator and existing kernel/userspace caches. To run only the BPI-R3 suites, manually dispatch **ARM64 system** with `bpi_r3_rescue=true` and `https_boots=0`; the unrelated virt guest matrix is omitted. H1 physical Linux boot remains independent; H2 physical Rescue and SD repair writes are unverified.

### Verify standalone U-Boot Rescue in QEMU

Prepare the ordinary BPI-R3 emulator build above and use a private build directory for the test card. The image builder fetches the SD FIP from the pinned [OpenLepus U-Boot release](../platform/boards/bpi-r3/openlepus-uboot.sha256) and verifies its SHA-256 digest. The standalone application uses the shared read-only MoonBit server and its own lwIP stack. The firmware callback table supplies raw Ethernet frames, time and console access. The emulated LAN is the only connected port.

```sh
moon run tools/firmware.mbtx -- rescue --uboot
moon run tools/image.mbtx -- bpi-r3 --uboot-rescue
OPENLEPUS_BPI_R3_TARGET=uboot-rescue moon run tools/e2e.mbtx -- bpi-r3
OPENLEPUS_BPI_R3_TARGET=uboot-rescue moon run tools/e2e.mbtx -- bpi-r3-rescue
```

The separate `bpi-r3/uboot-rescue-disk/sd.img` combines the original SD BL2, the custom FIP, Linux and `rescue.bin`. The fault case corrupts the kernel magic in a test copy. From that card, U-Boot loads the raw application at `0x60000000` and calls it through `go`. The test checks ARP in both directions, both HTTP locales, the diagnostics assets, rejected writes and console exit. It also compares a hash of the whole test card before and after Rescue. Use the image only in QEMU.

### BPI-R3 watchdog recovery

After preparing the emulator, kernel and ARM64 device programs above, run the [watchdog test](../tests/e2e/host/bpi_r3/watchdog_test.mbt) with `OPENLEPUS_BPI_R3_TARGET` unset.

```sh
moon run tools/image.mbtx -- device --watchdog
moon run tools/image.mbtx -- bpi-r3 --watchdog
moon run tools/e2e.mbtx -- bpi-r3-watchdog
```

The private `device-watchdog/boot.cpio` and `bpi-r3/watchdog-disk/sd.img` contain a [fault fixture](../apps/init/watchdog/). Never write this card to physical media. Only the test PID 1 accepts fault commands. The test checks the init hard link, the board manifest and all six service links against the production multi-call executable before boot. The normal, hardware and watchdog images use the same [PID 1 watchdog policy](service-management.md#bpi-r3-watchdog).

The fixture supplies progress from a separate process that reports its monotonic timestamp every 500 ms. The test stops that process with `SIGSTOP`, then blocks PID 1 itself on the next boot. Only this test sends fault commands. It checks the MT7986 TOPRGU mode, timeout and hardware reset status (bit 31) through read-only QMP queries. A software reset, pretimeout event or unsolicited boot fails the test.

One emulator process must boot the same private SD three times. After each fault the LAN client looks up its saved name before requesting its address again and checks the DHCP ACK. Idle periods longer than the hardware timeout before injection and after recovery check for false resets with the WAN disconnected.

## Private setup card

Give the owner the single bilingual `setup.html` card in private, printed or on offline media. Match the card to the device when provisioning it. The owner needs a LAN cable and a browser. No build directory, terminal or Internet connection is required. Keep the directory containing the card on the provisioning machine. It includes private material that must never accompany the handout.

| Disposable target | Card under the build directory |
| --- | --- |
| Standalone wired image | `device/setup.html` |
| Wired comparison router | `wired/setup.html` |
| Three-guest lab with direct Linux boot | `admin/setup.html` |
| Installed EFI or U-Boot router | `efi/admin/setup.html` or `direct/admin/setup.html` |

Connect to the LAN with automatic addressing and use the address on the card. For a virtual device, use its assigned loopback port. Compare the certificate name and full SHA-256 fingerprint with the card before opening the dashboard. Stop if either differs. The self-signed lab certificate is short-lived. Keep the matching card while using this disposable instance. Generating a new lab or factory identity invalidates the pairing with an older card. Never publish the card or include it in logs or screenshots.

## First setup

1. Use a trusted LAN. Anyone who can reach the dashboard can change settings without a password. Verify the certificate against the [private setup card](#private-setup-card). The dashboard opens in English or Simplified Chinese according to the browser preference. Other preferences fall back to Simplified Chinese. The language switch keeps the active trial and its deadline.
2. Under **Set up this router**, select **Set LAN address** to review the wired settings. Keep the current address or try a new LAN subnet with a matching DHCP range. Keep the router address outside that range. A WAN connection is optional. Wireless controls appear only if the device supports them.
3. If you change the address, renew your LAN connection and open the new HTTPS address. Verify the same certificate fingerprint before confirming. In the three-guest lab the LAN client follows the gateway, so keep the forwarded loopback URL. The single-guest wired lab has fixed forwarding and should keep its original LAN address.
4. Select **Confirm and save** within the 30-second trial. If disconnected, let the trial expire, reconnect to the previous address and start again. Closing the browser leaves the device timer running.

On installed systems, a factory reset clears wired and wireless settings and restarts setup at the factory address. The certificate, user files and system slots survive. Verify the certificate again with the original setup card. Direct Linux boot without an installed system has no Web reset action.

The [installed browser check](../tests/e2e/host/firmware/setup_test.mbt) starts each language with a fresh disposable EFI disk and a clean browser. A client on the isolated LAN renews its lease without any upstream guest. The check rejects a restart during a trial, interrupts that trial, then confirms the next. Two browsers verify a [device restart](firmware.md#diagnose-a-router-and-regain-access) and the saved LAN after one request. The check then resets the router and completes setup again.

## Standalone wired image

Use the [guest build](#build-the-guests) with `device` in place of `lab` for a single private initramfs. Each build generates a new test identity. Keep `_build/device/` private, including the setup card and the boot archive with its TLS key. Leave `OPENLEPUS_SERVICES`, `OPENLEPUS_EFI` and `OPENLEPUS_DIRECT_EFI` unset.

```sh
moon run tools/image.mbtx -- device
moon run tools/e2e.mbtx -- embedded-lan
```

The [ARM64 test](../tests/e2e/host/lan/embedded_lan_test.mbt) boots `device/boot.cpio` directly on QEMU `virt` with an empty ext4 disk at `/dev/vda`. The controller starts one DHCPv4 server and one DNS forwarder. Both workers ship in the archive alongside the manager and controller. A missing worker fails startup. There is no dnsmasq fallback.

An isolated Ethernet client obtains a lease and resolves its local name. A second boot reuses the disk and exposes only local HTTPS over loopback. The browser verifies the matching certificate and checks the saved lease. This test covers direct Linux boot in emulation. Physical port mapping and board storage need separate verification.

The standalone, BPI-R3 and [installed virtual device](firmware.md#choose-a-boot-path) production archives and the opt-in native maintenance archive omit BusyBox. The legacy serial-rescue profile remains frozen with its BusyBox applets until its replacement meets the recovery criteria. Independent lab peers and the explicit `direct-lab-reference` fixture still include BusyBox and are qualified separately.

### Inventory BusyBox dependencies

Use the [archive audit](../tests/e2e/host/shared/archive.mbt) on each device profile's private, uncompressed `newc` boot archive. For example, after building the standalone image above:

```sh
moon run tools/e2e.mbtx -- audit-image _build/device/boot.cpio
```

The command lists BusyBox-named entries and known ELF signatures, their hard and symbolic links, and executable scripts that call BusyBox, require a conventional shell or have a missing interpreter. It exits with status 1 for findings and 2 for an unsupported or malformed archive. Findings are expected in the retained legacy serial-rescue profile. Keep the archive private: it contains the device identity.

A clean inventory is necessary but does not prove that device code never calls a missing executable, identify every possible renamed BusyBox build, or verify boot and recovery. Review the runtime call sites and exercise each supported image without BusyBox separately. Compressed or concatenated archives must be unpacked or audited separately; they are not silently accepted.

## Wired device

The interactive `wired --device` command boots the [wired lab archive](../tools/run.mbtx) at `wired/boot.cpio` with dnsmasq. To exercise the OpenLepus DHCPv4 server and DNS forwarder together, use the [standalone wired image](#standalone-wired-image) at `device/boot.cpio` or the [BPI-R3 emulator](#install-the-bpi-r3-emulator).

After [building the guests](#build-the-guests), start one ARM64 guest with a disposable settings disk. Leave `OPENLEPUS_EFI` and `OPENLEPUS_DIRECT_EFI` unset.

```sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$build_dir/qemu/bin:$PATH"
moon run tools/run.mbtx -- wired --device 9443
```

Visit [the local dashboard](https://127.0.0.1:9443/) and verify the certificate against the [wired setup card](#private-setup-card). The WAN has no peer. Try changing the DHCP pool and confirm within 30 seconds. QEMU forwards loopback traffic directly to the initial LAN address. A LAN address change leaves that fixed mapping unreachable until rollback. Use the [three-guest lab](#open-a-session) to follow address changes. Press Ctrl+C to end the disposable session.

The launcher assigns `OPENLEPUS_WAN=eth1` and `OPENLEPUS_LAN=eth0` on this virtual board, disables simulated radios and supplies an ext4 disk at `/dev/vda`. The device has no station, serial command interpreter or upstream DNS provider. It starts with the static lab subnets. The [routing tests](../tests/e2e/host/routing/) confirm DHCP mode offline and then attach an isolated WAN server. They also reverse the two port roles and verify a DHCP lease with a single isolated peer on a socket-only LAN.

| Direct Linux profile | Programs and provisioning |
| --- | --- |
| Both comparison routers | Init, manager and [HTTPS worker](service-management.md#https-worker), BusyBox for basic Linux operations, nft and [dnsmasq](../platform/linux/reference.list) |
| [Wired](../platform/linux/wired-fixture.list) | `/network` and the [shared services](../platform/linux/admin.list). The base archive `wired/router.cpio` has no credentials. Only the private test boot combines it with `wired/identity.cpio`. |
| [Lab](../platform/linux/lab.list) | `/lab` supports peer roles and adds [radio tools](../platform/linux/radio.list) including ip, iw, hostapd, wpa_supplicant and their control clients. The lab has its own TLS identity and Wi-Fi credentials. |

Run the following check to compare the unpacked file lists and report uncompressed archive sizes for your build.

```sh
moon run tools/e2e.mbtx -- routing --test-name-pattern='wired device'
```

The same selection boots one guest without a settings disk and another with a read-only ext4 disk. With no disk, PID 1 must reap the failed network owner and retry before any settings become active. With a read-only disk, the dashboard stays reachable. Both locales report the failed save and the router restores the prior address pool at the original deadline.

Before adapting this profile to a board, verify its exact revision, boot medium and fallback, console, physical port and switch mapping, settings storage, identity provisioning and radio capabilities. QEMU cannot establish any of those facts for a physical device.

## Open a session

Set the emulator path in the current shell. For a single guest with a read-only dashboard, run the following commands.

```sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$build_dir/qemu/bin:$PATH"
moon run tools/run.mbtx -- guest 8787 256
```

Visit [the guest dashboard](http://127.0.0.1:8787/). The last argument is guest memory in MiB. The serial console accepts `status`, `restart`, `reboot` and `poweroff`. Stop this guest with `poweroff`.

For the complete lab, keep the same path and start the [three guests](../tools/run.mbtx).

```sh
moon run tools/run.mbtx -- wired 9443
```

Wait for a wired DHCP lease, then visit [the local management page](https://127.0.0.1:9443/) with the [matching setup card](#private-setup-card). Type `poweroff` in the router console to stop all three guests. The settings disk at `_build/wired.img` persists between sessions.

```text
Browser on 127.0.0.1:9443
         |
      Client ---- wired LAN ---- Router ---- simulated WAN ---- HTTP origin
                     10.42.0.1/24    192.0.2.2/24               192.0.2.1
                                   |
                          simulated Wi-Fi station
```

The client forwards the browser connection to its current gateway. After a LAN address change, the client renews its lease and the browser still uses the same loopback URL. TLS terminates on the router. Wi-Fi association uses simulated radios in the guest.

### Try a different IPv4 network

Use the three-guest lab for this exercise. Open the wired settings and start with the defaults. The upstream stays on the same virtual link. The second plan puts the client and the management address in different halves of one /23.

| Setting | Initial plan | Second plan |
| --- | --- | --- |
| WAN address and prefix length | `192.0.2.2`, `24` | `192.0.2.3`, `26` |
| Gateway | `192.0.2.1` | `192.0.2.1` |
| Management address and LAN prefix length | `10.42.0.1`, `24` | `172.22.9.1`, `23` |
| DHCP range | `10.42.0.100` to `10.42.0.150` | `172.22.8.240` to `172.22.8.249` |

1. Enter the second plan with gateway `192.0.2.65`. The form should reject it because the gateway is outside the WAN subnet. Correct the gateway and leave the other controls at their defaults.
2. Apply the change and leave it unconfirmed. The independent client should report mask `255.255.254.0` and `172.22.9.1` for both gateway and DNS. After the 30-second window the original network should return.
3. Repeat and confirm through the new management address. The client relay follows the new gateway. After reboot, check that both prefixes and the DHCP range persist. The controlled HTTP origin should see source `192.0.2.3`.

The [routing test](../tests/e2e/host/routing/) also changes the resolver setting, verifies the restored values and checks the DHCP options against [RFC 2132 §3.3](https://www.rfc-editor.org/rfc/rfc2132.html#section-3.3), [§3.5](https://www.rfc-editor.org/rfc/rfc2132.html#section-3.5) and [§3.8](https://www.rfc-editor.org/rfc/rfc2132.html#section-3.8). The lab provides `origin.test` locally. Reaching that name alone cannot demonstrate upstream DNS resolution.

### Observe LAN leases

The [lease event test](../tests/e2e/host/lan/lease_events_test.mbt) adds an independent client to the isolated wired LAN. It measures from the client's REQUEST or RELEASE to a matching lease list change in Chrome, including the automation round trip. Each REQUEST also requires a valid ACK. A second page stays subscribed during the two-reader run. The test separately checks manager restart, a disconnected client, a retained draft and continued forwarding.

Run the same test with the `combined`, `split` and `dhcp` service profiles. Set `OPENLEPUS_LEASE_SAMPLES=20` for repeated measurements. Keep the images, guest CPU count and browser fixed when comparing runs. These measurements cover lease observations. Applying a pool change and confirming it on disk have separate completion points.

### Demonstrate a WAN outage

Use the [English recording](../assets/demo/dashboard-en.gif) or [Simplified Chinese recording](../assets/demo/dashboard-zh-CN.gif) for a short walkthrough. Both use the generated system page and real Wasm-GC client in Chrome. The [interface fixture](../tests/e2e/browser/ui/fixture_test.mbt) supplies synthetic observations at selected times. No router receives these events.

| What to watch | Before the outage | While the WAN is unavailable | After a new lease |
| --- | --- | --- | --- |
| WAN | DHCP address `192.0.2.40/24`, gateway replies | First the gateway stops replying. At expiry the old WAN address and resolver disappear. | `198.51.100.60/25` and a different gateway appear. Traffic resumes. |
| DNS | Local service ready, upstream answers | Upstream queries time out, then no upstream remains. The local check stays ready. | A new upstream answers. A gateway reply alone cannot establish this. |
| Local access | LAN `10.42.0.1/24`, two recorded leases | The local page keeps updating. Neither a recorded lease nor a live page proves forwarding. | The LAN address and two records remain visible. |

For a live demonstration with independent evidence, follow [WAN lease recovery](#verify-wan-lease-recovery) in the isolated native provider lab. Ask a downstream client to renew and resolve a local name during the outage. After recovery use the changed upstream HTTP destination to demonstrate forwarding. The [host preview](development.md#read-only-demo) only shows host readings.

Two separate demonstrations cover different failures. [Try a different IPv4 network](#try-a-different-ipv4-network) and leave the trial unconfirmed to see the saved settings return. For an unbootable Linux image, [exercise same-card Rescue](#verify-rescue-on-the-same-virtual-tf-card) on disposable virtual media. Losing the dashboard connection by itself does not start Rescue.

### Verify WAN lease recovery

The automated [WAN test](../tests/e2e/host/routing/browser_test.mbt) boots a separate [upstream peer](../apps/network/uplink_fixture.mbt) on an isolated link. Only this peer resolves `transfer.example.com`. The answer has a 300-second TTL and changes between networks. Both the resolver and the HTTP destination require a default route.

| WAN lease | Default gateway | DNS server | HTTP destination |
| --- | --- | --- | --- |
| `192.0.2.40/24` | `192.0.2.1` | `203.0.113.53` | `203.0.113.80` |
| `198.51.100.60/25` | `198.51.100.1` | `203.0.113.54` | `203.0.113.81` |

For the `dns` and `native` profiles the upstream leaves the listed primary address unassigned. Only the second resolver in DHCP option 6 can answer, first `203.0.113.55` and then `203.0.113.56`. Check the ordered resolver file, the successful alternate count and the translated HTTP response. During the outage the wired client renews its lease and verifies a local DNS answer over TCP. Both dashboard languages distinguish local readiness from the absence of an upstream.

The [lease name test](../tests/e2e/host/lan/dns_leases_test.mbt) queries from a separate client. It follows a previously missing name through acquisition, renaming, worker replacement, release and address reuse. With the native DHCP worker it also checks duplicate names and a short lease through expiry. The reference server enforces a longer minimum lifetime. A second case narrows a confirmed pool during a trial. A peer verifies that the excluded name disappears, returns after timeout and stays absent after a confirmed change. A second valid name must remain resolvable.

The test waits for a renewal, takes the upstream offline and waits for actual expiry. It checks Linux addressing, the default route and the resolver file independently of both dashboards. A downstream client obtains another LAN lease and reaches local management during the outage. After reconnection, a fresh HTTP response identifies both the translated source and the new destination. The test also boots the saved DHCP mode offline and switches back to the saved static configuration.

## Service targets

Check the [capabilities of each runtime](architecture.md#service-targets) independently. Use the same commit for the host tests, isolated Linux router and pre-boot firmware. Record the profile and client for each observation.

| Target | Workload and evidence | Limit of the check |
| --- | --- | --- |
| Host LLVM and Wasm-GC | [Shared service tests](../libs/model/service/) exercise role mapping, stale observations, a single pending request, cancellation and timer wraparound. | No real transport. |
| ARM64 Linux | The [dedicated wired client](../tests/e2e/host/network/link.mbt) obtains a lease, checks the options and queries local DNS from that address. [Controller tests](../tests/e2e/browser/routing/services.mbt) compare worker identities and observe recovery on two subnets. | A local TXT reply verifies one DNS listener. Only the separate DHCP transaction demonstrates assignment. |
| ARM64 UEFI | Run the [Web Rescue tests](firmware.md) with Linux unavailable. Exercise read-only diagnostics and provisioned installation separately. Verify operation state and event delivery. Check [localized output](i18n.md#acceptance-criteria) when presentation changes. | The standard fixed address proves HTTP reachability. Check a UDP service only with its own directly attached client and no competing responder. |

The [portable probe](../libs/model/service/probe/) accepts four bytes, `WR` followed by a two-byte nonce. Verify an immediate `AC` and one `TM` carrying the same nonce after 200 ms. Ignore further requests while the timer is pending. Stop before expiry and require no late reply on restart. Repeat idle and concurrent HTTP runs and check that a vanished peer cannot stall service. Live Linux and EFI verification of this fixture requires dedicated test builds. Production images expose no probe port.

### Check the portable service

Build the [lab guests](#build-the-guests) and install the [firmware prerequisites](firmware.md#reproduce-the-tests) first. Keep one revision and one build directory throughout. Use a fresh build directory for a new disposable identity. Keep all provisioned images private.

```sh
moon test libs/model/service/probe --target llvm --deny-warn
moon test libs/model/service/probe --target wasm-gc --deny-warn
moon run tools/run.mbtx -- probe linux
moon run tools/run.mbtx -- probe rescue
moon run tools/image.mbtx -- factory --direct
moon run tools/run.mbtx -- probe direct
moon run tools/run.mbtx -- probe recovery
```

The [ARM64 test](../tests/e2e/host/services/service_probe_test.mbt) connects exactly two QEMU NICs over an isolated loopback stream. The [Linux client](../apps/network/probe_client.mbt) at `10.0.2.20/24` contacts `10.0.2.15:19244` without DHCP, DNS or a QEMU user network. The Linux case starts a [lab worker](../apps/network/probe.mbt), repeats the exchange after both processes restart and has no HTTP server. Only the verification guests without a system slot accept these two roles.

Each firmware run loads the standalone EFI application through external UEFI firmware, without Linux or a bootable system disk on the server. Set `OPENLEPUS_RESCUE_FIRMWARE` to the host's ARM64 EDK II file. Check SNP initialization, inspect the ARM64 PE and require an empty import directory. The [raw UDP adapter](../tests/rescue/probe.c) copies the accepted source and four bytes before returning the receive buffer. The SNP pump polls timers independently of traffic and needs no Linux socket, filesystem, worker or Async runtime. Keep the fixed [Web Rescue address](firmware.md#diagnose-a-router-and-regain-access) available throughout.

| Target | Firmware policy | Additional checks |
| --- | --- | --- |
| `rescue` | Standalone read-only diagnostics | Both languages, heartbeat timeout and subscriber limit in Chrome |
| `direct` | Read-only diagnostics after the boot scan | Both languages, direct boot, signed A/B trials and rollback |
| `recovery` | Provisioned browser installation and repair | Matching recovery NIC and [disposable writable media](firmware.md#offline-installation-and-browser-repair) in the separate installation suite |

Every probe run abandons a sender after its acknowledgement. A different socket checks invalid lengths and tags, races a competing sender against the accepted request, checks for stray replies, then completes 26 exchanges. Firmware runs also read seven pages and the initial event and two heartbeats on a live subscription. A control with UDP disabled checks port silence and repeats the HTTP traffic at the same cadence. Record the worst client times in milliseconds. Allow 2 s per UDP exchange, 3 s per page or initial event and 10 s per heartbeat under emulation.

The [runner](../tools/run.mbtx) builds all four combinations of `OPENLEPUS_RESCUE_PROBE` and `OPENLEPUS_RESCUE_METRICS`. Both default to zero. The `-probe` and `-metrics` suffixes distinguish test payloads. Compare file sizes without counters, with no disk attached for those runs. Repeat with [counters](../tests/rescue/metrics.c) and a damaged, read-only disk. QMP verifies the attached drives before and after the client transaction. The client checks the reported media state. The writable installation check runs separately with both flags off.

With both flags enabled, the EFI application injects a request into its own instance before processing any frames. It stops with a pending timer, checks that the stopped instance ignores input, rebinds its single UDP port and verifies that the old timer stays cancelled. This startup check sends no packets. Only real client exchanges count toward the 28 acknowledged requests and 28 elapsed timers.

Allow at most 4 KiB additional space in each EFI file, one 4 KiB PE image page, 256 more tracked heap bytes and one UDP control block for this probe. Report allocator peaks against separate 64 KiB limits for the MoonBit runtime and lwIP heap. Record TCP and UDP control blocks separately. These figures exclude driver storage, EFI allocator overhead and other static buffers. The counters are test instrumentation. Reassess all limits for each real protocol and confirm them on physical hardware before relying on them.

### DHCP in Web Rescue

The standalone `moon run tools/run.mbtx -- probe rescue` run also builds two opt-in variants with `OPENLEPUS_RESCUE_DHCP=1`. The normal diagnostic image still uses only its fixed address. Keep the UDP probe off for DHCP. Use one dedicated virt NIC with MAC `52:54:00:00:03:01` on an isolated Unix stream. Never connect this experiment to an existing LAN or a QEMU user network.

The [firmware test](../tests/e2e/host/lan/rescue_dhcp_test.mbt) boots the actual EFI application. The server at `10.0.2.15/24` can give out `10.0.2.32` through `10.0.2.35` for up to 60 seconds. The DHCP-only profile advertises neither a default route nor a DNS server. Check the following paths separately.

- Replay the [Linux DHCP cases](../tests/e2e/host/network/allocation.mbt) on the recovery link. Exercise three simultaneous renewals and check the two-second exchange budget. Cold boot with no disk and again with damaged read-only media. Verify that neither test starts Linux on the server.
- An [ARM64 client](../apps/network/rescue_client.mbt) runs udhcpc, checks the options and opens HTTP from its leased address. A [loopback bridge](../tests/e2e/host/lan/rescue_peer_test.mbt) carries requests for known diagnostic routes over the client console. Chrome checks both languages, a fresh event and the next heartbeat on the same stream. Keep page and first-event times under three seconds and heartbeat intervals under ten seconds.
- Scan a separate 145 MiB read-only image. QEMU limits reads on this fixture to 32 MiB/s so the scan spans a DHCP retransmission even on a fast host. Begin renewal after Chrome observes the busy state. After the ACK, verify by QMP that disk reads have started and the scan is still incomplete. Verify the result and the next heartbeat.
- With DHCP disabled or all four addresses still occupied after disconnect, require a failed lease attempt before explicitly setting `10.0.2.20/24`. Repeat the browser checks. Do not switch to a static address in a lease test.

Compare matched images without instrumentation. Allow an additional 32 KiB for the EFI file and 40 KiB for the loaded PE image. Check the tracked runtime and lwIP heaps independently against 64 KiB each. The adapter reuses the two SNP buffers, adds no static frame or UDP control block and handles at most one incoming frame and one DHCP reply per pass. The installation upload window remains 128 KiB. Use separate disposable media for installation and repair.

The isolated ARM64 client reports each bind or renewal as `lease-check`, with rejected field names and the parsed lifetime in seconds. Malformed or missing durations are unavailable. Raw callback values are excluded. The original accepted-lease event and manual-renewal rules remain separate from this diagnostic line.

### DNS in Web Rescue

The optional `rescue-dhcp-dns` image lets a directly attached client open `http://rescue.test/` without a working system disk. Build with both `OPENLEPUS_RESCUE_DHCP=1` and `OPENLEPUS_RESCUE_DNS=1` on the same isolated link as the DHCP test. The default image and the DHCP-only image retain direct access at `http://10.0.2.15/`. Neither starts DNS.

The firmware offers its address in DHCP option 6 only if the client requests it and both DNS transports started. If either bind fails, it releases the other transport and keeps DHCP and HTTP available. There is no gateway, forwarding, persistent cache or lease import. The single A record has TTL zero. AAAA yields NODATA, missing names under `.test` yield NXDOMAIN and external names receive REFUSED. The server never advertises recursion.

After [building the guests](#build-the-guests), run `moon run tools/run.mbtx -- probe rescue`. It includes the following checks.

- [UDP and TCP](../tests/e2e/host/lan/rescue_dns_test.mbt) use a private loopback stream. Check the reply source, mixed case, EDNS, the 1,232-byte limit, split and consecutive TCP frames, a third connection and recovery of both occupied slots. Check direct HTTP and UDP while both slots are occupied.
- [Chrome](../tests/e2e/host/lan/rescue_name_test.mbt) opens both languages through a loopback proxy restricted to the recovery origin. The [ARM64 client](../apps/network/rescue_http.mbt) resolves the name using only its leased resolver before connecting. It checks the result and sends the name in the HTTP Host header. The host never supplies an address. Verify renewal, a fresh lookup and continued event delivery during a disk scan.
- [Linux takeover](../tests/e2e/host/lan/rescue_lease_recovery_test.mbt) checks the Linux readiness name and recovery name before and after a firmware boot with the state disk attached read-only. Verify that each name belongs to its expected system and that Linux restores its own settings and leases.

The [transport adapter](../platform/efi/rescue/dns.c) reserves one UDP control block, one TCP listener and two TCP client slots. A partial frame has two seconds from its first byte. Idle and unacknowledged responses expire after three seconds. A peer can have one outstanding reply. Each pump pass submits at most one TCP answer and handles at most one incoming frame. Replies fit in 512 bytes. The larger synthetic TXT record set in the [codec test](../libs/model/service/dns/firmware_test.mbt) exercises truncation separately.

Compare uninstrumented files with the DHCP-only build. Allow an additional 48 KiB for the EFI file, 64 KiB for the loaded EFI image and 8 KiB for static DNS transport storage. Instrumented images retain the separate 64 KiB runtime and lwIP heap limits, 24 TCP control blocks and the existing HTTP, event and upload budgets.

### Compare LAN roles

After [building the guests](#build-the-guests), use the `native` [profile](service-providers.md) on direct Linux boots to test the OpenLepus DHCPv4 server and DNS forwarder selected for the new board. For a reference, run the standard routing suite with `combined`, the current development default that runs one dnsmasq process per subnet. Compare the profiles with independent clients.

The [four-address fixture](../tests/e2e/host/network/allocation.mbt) uses a private QEMU link, a fresh disk and a single DHCP server. Measure from DISCOVER through ACK and successful ARP. The [controller cases](../tests/e2e/host/lab/workers.mbt) sample the LAN providers' proportional set size (PSS) at the first verified lease and local DNS readiness. Count a shared process only once.

```sh
for profile in combined split dhcp dns native; do
  OPENLEPUS_SERVICES=$profile moon run tools/e2e.mbtx -- dhcp
  OPENLEPUS_SERVICES=$profile moon run tools/e2e.mbtx -- lease-pair
done
for profile in dhcp native; do
  OPENLEPUS_SERVICES=$profile moon run tools/e2e.mbtx -- reservation-ui --test-name-pattern='wired guest reservations'
done
for profile in split dns native; do
  OPENLEPUS_SERVICES=$profile moon run tools/e2e.mbtx -- dns-transport
done
for profile in split dhcp dns native; do
  OPENLEPUS_SERVICES=$profile OPENLEPUS_TEST_MODE=quick \
    moon run tools/e2e.mbtx -- routing --test-name-pattern='WAN DHCP|interrupted network|service readiness|wired device'
done
```

The [WAN scenario](../tests/e2e/host/routing/browser_test.mbt) exchanges leases with an independent upstream, checks renewal, expiry, NAK and recovery, and confirms the controller starts no BusyBox WAN client. On the ordinary lab layout, QMP also disconnects and reconnects the virtual WAN NIC: the guest reports carrier independently. Check that the leased address, default route and DNS disappear while LAN Web remains available. Verify reacquisition and peer forwarding before measuring renewal on the new lease. This is virtual-link evidence; physical cable and board behavior need separate qualification.

The [scope tests](../tests/e2e/host/lan/lan_scope_test.mbt) attach an ARM64 client and a `mac80211_hwsim` station to a shared bridge, then repeat with a separate radio subnet. The bridge exists only in the verification guest. Check the pool and DNS policy, move a DHCP identity across links, change the identifier, exhaust the six-address LAN and restart the access point. The separate radio has its own DHCP process. The wired dashboard stays reachable in both cases. These tests cover simulated Wi-Fi. The independent [Web Rescue link](#service-targets) uses its own pool.

```sh
OPENLEPUS_SERVICES=native OPENLEPUS_TEST_MODE=quick moon run tools/e2e.mbtx -- lan-scope
```

Omit `OPENLEPUS_TEST_MODE` for normal deadlines. The direct wired router always uses 30 seconds. The setting affects only the lab router and the direct wired test command line. It does not change the independent clients or installed firmware.

The [cold boot comparison](../tests/e2e/host/lan/lease_recovery_test.mbt) keeps the state disk, changes the vCPU count and requests the previous address. Measure the interval through ARP. When dnsmasq has no binding, the test waits 600 ms for silence before starting a fresh discovery. Report that wait separately. A second fixture fills 4,096 slots with one returning client and 4,095 long records. Verify local DNS during recovery and check the lifetime delivered to the returning client.

The [wired trial](../tests/e2e/host/lan/reservation_lease_test.mbt) hands the LAN from an ARM64 management client to independent DHCP peers during a pending removal. A client leases the address before rollback. Its original deadline limits renewal. After release, only the reserved MAC can obtain it. The [dashboard test](../tests/e2e/browser/ui/reservation_ui_test.mbt) uses two locales on the same router to confirm, roll back and remove a reservation.

The [Linux and firmware transition](../tests/e2e/host/lan/rescue_lease_recovery_test.mbt) in the Rescue probe stops each owner before starting its successor. Linux leaves a dynamic binding and an unused reservation. Firmware sees the state disk read-only and serves a different subnet. Compare the disk digest before and after Rescue, then boot Linux from that disk alone. Check the old address against a competing client before the original client's INIT-REBOOT request. Verify the reservation independently.

Require exactly one owner per active role and subnet. Verify DHCP with DNS paused, a DNS restart with DHCP still running, lease service replacement with DNS still running, both dashboard languages, confirmation, expiry, interrupted trials, observer reconnect and WAN loss and return. Record [protocol differences](protocols.md#observed-differences) separately from availability. Omit `OPENLEPUS_SERVICES` on a fresh boot for the reference run.

### Compare Linux service layouts

Check the [Linux launch contract](service-management.md) with the [role matrix and commands](../tests/service-layouts/README.md). Compare separate, network-family and single service executables with the same worker parent. Then hold packaging constant and switch between the controller and PID 1. Real LAN traffic still uses combined dnsmasq. The synthetic workers exercise startup, retirement and retry. Isolated ARM64 guests verify native WAN leases, trial rollback, reboot and the first forwarded round trip.

### Qualify hard-link command entries

The current service layouts still use `lepus <role>`; the following checks are acceptance criteria for their migration, not claims about already shipped images.

- Inspect each production, development and maintenance image after packaging and at runtime. Confirm every OpenLepus service role, including manager and network controller, and each included maintenance command has its intended hard-link name. Compare both device and inode, verify one backing ELF and count its storage once. Check ownership, permissions, link collisions and filesystems that cannot create hard links.
- Invoke each included diagnostic by its hard-link name with valid, invalid and extra arguments. Compare results, exit status and permissions with the corresponding typed operation. Verify `argv[0]` cannot bypass console checks, service admission or rejection of retired WAN callback markers.
- Start every service through its intended supervisor, verify executable identity and the complete parent and argument chain independently, then test restart, lock ownership, controller takeover and manager replacement. Reject forged names, unexpected parents and unauthorized direct starts. Confirm a shared inode does not merge the roles into one process.
- On maintenance media, press Enter to open the interactive hard-link shell, run multiple commands without a prefix, and check command echo, exit, termination and fresh sessions without a password. Verify Web management and recovery with the optional shell omitted. Run the same tests in isolated ARM64 guests and separately record physical-board evidence.

## Automated checks

```sh
moon run tools/run.mbtx -- test --quick
moon run tools/run.mbtx -- test
```

The quick run executes the [guest checks](../tests/e2e/host/guest/dashboard_test.mbt) and [routing checks](../tests/e2e/host/routing/) concurrently. Only the verification guest uses shorter confirmation windows of 15 seconds for wired settings and 6 seconds for Wi-Fi. The full run executes both suites in sequence with the usual 30-second windows. Each checks image hashes before and after the tests and uses temporary disks.

[GitHub Actions](development.md#local-feedback-and-github-actions) runs the quick suite on ordinary code pull requests and the full suite on code pushes to `main`. The guest step names the selected mode. A pull request that changes the pinned QEMU package uses comparison mode instead.

The suites cover 256 and 512 MiB guests, live subscriptions, service and guest restarts, DHCP, DNS, forwarding, management isolation, configuration trials, persistence and operation during an upstream outage. Chrome checks all five [service observations](control-plane.md#what-a-controller-can-repair) in SSE messages. During a wired trial, the two radio observations remain available while wired checks pause.

The routing suite injects write, rename, directory sync and restoration failures on a disposable settings disk. It checks both dashboard languages, observes the controller through a persistent fault, rejects competing changes and reboots with an unresolved replacement. It compares the [recovered records](control-plane.md#interrupted-saves) with the confirmed wired and wireless settings. These faults exercise the software recovery protocol. Physical power loss requires separate board tests.

The [service checks](../tests/e2e/browser/routing/services.mbt) compare fresh local DNS observations after upstream loss, a paused process, a missing PID file and a stopped instance on each subnet. The verification guest reports process IDs over its serial console so the test can check which service restarted. The public feed exposes the check time, condition and verified repair count. It excludes process IDs and settings credentials.

The [Chrome interface tests](../tests/e2e/browser/ui/interface_test.mbt) supply timed snapshots to the real Wasm client. They advance the device clock across a lease expiry, remove a station while retaining its address record and compare a successful empty query with an unavailable one. They also cover missing observations, reconnects and the six-second [observation limit](reactivity.md#network-observations).

The routing suite checks the public frames against both dashboard languages. Two direct Linux boots use zero and one simulated radios. Empty inventory reports absence. An incomplete pair leaves readiness unknown. Both keep wired DHCP and local management available. With the normal pair, the suite observes unchanged settings while idle and delays the station's arrival by 11 seconds during radio activation. Both periods cross the ten-second [controller limit](control-plane.md#what-the-dashboard-can-verify) with a live controller. The extra owner and origin commands below are confined to their respective direct Linux verification guests.

| Test condition | Expected result |
| --- | --- |
| `restart` interrupts the Web manager (`/router`) | The page loses its connection, forwarding continues and a snapshot restores eligible actions. |
| `pause-origin` suspends the upstream HTTP process | A wired client request fails, the gateway answers a new ping and another HTTP request fails. Internet access stays unverified. `resume-origin` restores the controlled service. |
| `pause-owner` suspends the network owner (`/lab`) | Gateway and radio observations expire first. The controller then becomes stale in both languages. The feed stays live and direct write requests receive HTTP 503. |
| `resume-owner` continues that process | Unchanged settings can become editable. A pending trial keeps its deadline across a manager restart. An expired trial rolls back before the page reports the outcome. |
| The upstream guest stops | The gateway stops replying while local management remains available. |
| `stop-owner` ends the network process | The manager loses write authority until a replacement establishes progress. The confirmed AP returns even with the upstream offline. |
| `kill-owner` interrupts a trial | Init waits for the previous process to exit. Its replacement restores the confirmed configuration and rejects old confirmations. |
| `hold-radio` repeatedly interrupts the radio task | The dashboard reports unknown radio state while wired forwarding and management continue. `clear-radio` allows recovery. |

The [interruption tests](../tests/e2e/browser/routing/interrupted.mbt) stop the owner between activation and publication, after admission of a confirmation, during an unresolved save and at rollback. After each restart, the tests time a new forwarded response from the independent client and count the matching daemons. They also reuse an old trial identifier with a matching deadline after owner replacement and after a whole-device reboot.

The [firmware checks](firmware.md) exercise the same [subscription rules](reactivity.md) across a reboot. In the Linux A/B test the open dashboard first loses its connection, then obtains a fresh snapshot of the confirmed version before a full reload. Forwarding can resume before the management service is available.

In pre-boot Rescue, two browsers watch the same disk check in different languages. A waiting page receives the latest result once a stream becomes free, without another disk read. The [installation and repair test](../tests/e2e/browser/routing/rescue.mbt) also interrupts a transfer, reloads an observer during a write and drops the first request for the upload module. Browser assertions distinguish device write progress from the initiating browser's upload bar.

A successful run reports zero failures and unchanged image hashes. Guest serial logs are saved in `_build/kernel/serial/`.

The [system workflow](../.github/workflows/guest.yml) also offers `full_trials`, `clean_kernel` and `compare_qemu`. Comparison uses a second emulator on PATH and the same images in both runs. A clean build bypasses the kernel cache.

The [activity interface cases](../tests/e2e/browser/ui/activity_ui_test.mbt) exercise delayed replies, a second operator, unavailable writers and local filtering on narrow screens. The [ARM64 history test](../tests/e2e/host/lan/activity_test.mbt) compares live steps with storage faults, rollback and an independent process replacement observation. It also opens Diagnostics after a repair with no browser connected. [Web Rescue](../tests/e2e/browser/routing/rescue.mbt) exercises its separate pre-boot event stream during upload and reconnect.

## Router startup

The [shared lab](../tests/e2e/host/lab/console.mbt) measures cold starts from router QEMU launch. The firmware trial test measures a warm start from the browser's restart request. Other lab tests start the warm timer at the serial reboot command. All elapsed times use one monotonic host clock in milliseconds. QEMU launch approximates power-on in emulation. It includes emulator setup. Warm starts include shutdown and reset.

### First forwarded round trip

The [forwarding test](../tests/e2e/host/lan/forwarding_test.mbt) starts two [fixed-address peers](../apps/network/forwarding_probe.mbt) on isolated Unix links before starting the router. The client knows its virtual gateway's MAC address and sends a numbered UDP request every 50 ms. The upstream replies only when it sees the expected translated WAN address. The client accepts only the current sequence from the expected endpoint within that interval. A warm start requires a new loss followed by recovery after the new PID 1 appears.

**Use `forwarded` for the first successful round trip.** This measures one existing client's IPv4 path to a controlled origin, including return traffic. It excludes client boot, address acquisition, DNS and browser startup. It cannot establish public Internet access or continuous availability. The sampling interval, guest scheduling and serial delivery affect the result. A late response can push the observation into a later interval.

After [building the guests](#build-the-guests), run the direct Linux check alone. For Direct EFI, first build the [direct image and application](firmware.md#embedded-diagnostics-and-ab-trials).

```sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$build_dir/qemu/bin:$PATH"
moon run tools/e2e.mbtx -- forwarding
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/direct.efi" OPENLEPUS_BOOT_RUNS=20 \
  moon run tools/e2e.mbtx -- forwarding
```

Each run uses a new disk and performs one cold start and one reboot. Set `OPENLEPUS_BOOT_RUNS` to 1–100 (default 1) and `OPENLEPUS_ROUTER_CPUS` to 1–4 (default 1). Select external firmware with `OPENLEPUS_EFI` and the [matching disk](firmware.md#reproduce-the-tests); set `OPENLEPUS_DIRECT_EFI` for the direct-layout application. Actions measures direct Linux, legacy EFI and Direct EFI, including one and two vCPUs on Direct EFI.

| Milestones | What the host observes |
| --- | --- |
| `slot`, `kernel-read`, `kernel-verified`, `archive-read`, `archive-verified`, `handoff` | Direct EFI checks the selected slot, reads and verifies both payloads, then starts the Linux stub. The legacy loader reports selection, kernel read and stub handoff. Direct Linux skips these markers. |
| `linux`, `unpack`, `initrd`, `init`, `pid1` | First Linux banner, initramfs unpack start, initrd release, kernel invocation of init and PID 1 ready after early mounts and console setup. Other kernel work can overlap unpacking. |
| `owner`, `ports`, `settings` | The network controller starts. Port discovery and loading confirmed settings or defaults run concurrently. |
| `wan`, `route`, `lan`, `policy`, `forwarding-enabled` | WAN setup, static route selection, LAN setup, packet policy and kernel forwarding follow the [wired dependencies](architecture.md#router-startup). In DHCP mode the route step leaves the port unnumbered until the first accepted lease. |
| `forwarded`, `dhcp-dns`, `https`, `routing` | The independent client sees a reply. The router reports completion of each listener startup and its wired checkpoint. A successful reply can precede that checkpoint. |

Each [summary](../tests/e2e/host/shared/forwarding.mbt) shows cumulative times and the interval since the latest listed prerequisite. Parallel intervals overlap. Use the raw per-boot diagnostics to compare other pairs. Repeated runs report nearest-rank p50 and p95 **after** computing each interval within its own boot. Below 20 samples p95 is the maximum. A dash marks missing evidence or reversed receipt order across serial streams. Missing required milestones fail the test. Compare repeated runs on the same path, emulator and host under similar load.

### Client and management startup

The existing browser suites start their peers after the wired checkpoint. Their Actions summaries include client and management startup separately. Fault injection and partial radio inventories have separate test diagnostics. The browser installation row includes the pre-boot transfer.

| Milestone | Observation |
| --- | --- |
| `pid1` | The kernel has started init. |
| `http-listener` | The manager announces its listener inside the guest. |
| `routing` | The [wired activation tasks](architecture.md#router-startup) have completed and the controller has published its first checkpoint. |
| `client-start`, `discover`, `lease` | Client launch, first DHCP discovery attempt and configured wired lease. The interval from discovery to lease includes retries and client configuration. |
| `wired-https` | The first HTTPS request through the simulated wired client returns 200. This includes client boot and DHCP. Warm boots reuse the client and skip this request. |
| `dashboard` | Chrome displays fresh subscription data. Cold boots include launching Chrome. Warm boots measure reconnection. |
| `station-dhcp` | The simulated Wi-Fi station has obtained a lease. Direct Linux verification first exercises a rejected password. |

The router defaults to one vCPU. Set `OPENLEPUS_ROUTER_CPUS` to 1–4 for the [interactive lab](../tools/run.mbtx) or a system suite. The client and upstream each keep one vCPU. The two partial radio cases always use one and two router vCPUs respectively.

```sh
OPENLEPUS_ROUTER_CPUS=2 moon run tools/run.mbtx -- test --quick
```

The upstream and wired client start together when routing is ready. The first dashboard sample can precede the wireless lease. Compare the same boot path, vCPU count, trial mode, emulator, runner load and milestone across several runs. Subtract `pid1` from `routing` in each run to separate guest userspace work from kernel startup. For a suspected regression, check init, the listener and routing first, then compare the wired and wireless paths separately. Earlier dashboard timings included waiting for the wireless checks and rejected HTTP requests.

On a normal cold boot and after a requested reboot, the dashboard must become live on the first manager start. Counting launches catches a failed manager startup even when a fast retry hides it from the browser. Deliberate service restarts and [missing-manager rollback](firmware.md#embedded-diagnostics-and-ab-trials) have separate checks.

### Guest test diagnostics

Set `OPENLEPUS_TEST_LOG` in the host test runner or select **Guest test diagnostics** when starting the guest workflow manually. This controls the first wired HTTPS request, service readiness and replacement, firmware trials, fallback and Web Rescue transfer timelines.

| Level | Successful observation | Failure or cancellation |
| --- | --- | --- |
| `off` | Silent | Silent |
| `error` (local default) | Silent | Timeline |
| `info` (Actions default) | One-line summary | Timeline |
| `debug` | Timeline | Timeline |

The test runner still reports assertions, test results and benchmark measurements. Service, firmware and Rescue traces retain the last 24 steps, their elapsed milliseconds and a count of earlier steps dropped. Compare the last device write frame with the last percentage rendered by the browser. Receiving HTTP 202 alone does not establish that the browser showed the write or that the next boot succeeded.

For a direct wired lab boot, the runner can add `/run/https-trace` to a disposable archive. It skips this with `off`, on embedded images and in layout comparisons. Compare the worker's accept, TLS, request, upstream write, response and completion markers with the client's timeline. Times are host observations. A missing marker does not identify which endpoint closed a connection. On failure the runner allows up to 250 ms for a marker already in transit, without retrying the request.

To isolate the [first HTTPS GET](../tests/e2e/host/lan/wired_https_test.mbt), select **ARM64 system** and set `https_boots` to 1–50 and diagnostics to `debug`. Odd boots use the reservation test's `dhcp` profile. Even boots use the `split` profile and the read-only settings fixture. Each boot gets a fresh guest, disk and connection. The test checks that the first request reaches a guest with one `/router` manager and one `/router httpd` process with a distinct PID. The first failure stops the series. The Native test uses curl for the first GET and OpenSSL for ALPN and HTTP/2. For a local run with the [lab images](#build-the-guests), pinned QEMU and tcpdump on `PATH`, use

```sh
OPENLEPUS_TEST_LOG=debug OPENLEPUS_HTTPS_CAPTURE=guest OPENLEPUS_HTTPS_BOOTS=2 moon run tools/e2e.mbtx -- wired-https
```

The [packet diagnostic](../tests/e2e/host/shared/tcp.mbt) reads a private, truncated QEMU LAN capture. Set `OPENLEPUS_HTTPS_CAPTURE=both` to also observe the forwarded test port on IPv4 loopback if permitted. Local runs never elevate privileges. Hosted wired reservation, routing and standalone image checks request both views. Debug logs show successful requests too. With `off`, neither capture runs. Never publish the raw capture.

Each [summary](../tests/e2e/host/shared/tcp.mbt) starts its own clock at the first SYN. Read events as elapsed milliseconds, direction, TCP flags and payload length. `c>s` points toward the listener on that leg. `first-close` records the first observed FIN or RST. An absent SYN, unavailable capture or missing close event is inconclusive.

Only 24 events are printed. The directional totals count observed TCP payload bytes across up to 96 packets, including TLS overhead and any retransmissions. The two TCP streams have separate sequence spaces. Correlate their directions and activity with TLS, the proxy and the client's response events. A client hangup by itself does not establish a reset on the wire.

After a rejected Rescue image, compare upload completion, document routing in Chrome, HTTP status, navigation commit and load. If reload fails with diagnostics enabled, look for the second page's event count during navigation and milliseconds since its last event. A separate HTTP client requests one static asset with a 1.5 second timeout. A response establishes reachability only at the time of that check. The original failure stands. The runner does not repeat the navigation or upload.

These diagnostics use selected milestones and numeric fields. They do not dump raw serial output, headers, credentials, payloads or configuration. No level changes the installed Linux system, EFI image or the activity shown to an operator.

## Physical board descriptions

With a local kernel source tree and device tree tools installed, `moon run tools/build.mbtx -- board-check` compiles and inspects device trees for OpenWrt One, Banana Pi BPI-R3 and BPI-R4. It reports missing or unresolved serial aliases. This checks descriptions only. It does not boot a board, access a physical device or produce a flashable image.
