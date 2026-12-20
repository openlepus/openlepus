# Firmware and recovery

The hardware pilot starts with a first installation on a new development board. These experiments exercise installation, signed A/B slot writes and recovery on disposable QEMU ARM64 `virt` disks with 512-byte sectors. Keep every guest isolated. The pre-boot server uses HTTP on a restricted virtual network. No image here is intended for physical hardware.

## Choose a boot path

| Path | System disk | Recovery |
| --- | --- | --- |
| Direct Linux boot | Temporary settings disk | The [network lab](testing.md) loads the kernel and initramfs directly. |
| [U-Boot](../platform/uboot/ab.env) | 145 MiB | Embedded Rescue starts even when Linux cannot boot. The default build offers diagnostics. A provisioned build also supports browser installation and repair. |
| [EFI loader](../platform/efi/loader/boot.mbt) | 193 MiB | A third Linux slot, R, holds a separate recovery system. |

The [image builder](../tools/image.mbtx) creates a device identity, calibration data and a public update key outside the system slots. Each factory build creates a new device identity and a separate [private setup card](testing.md#private-setup-card). Give just that card to the owner offline. The device name and certificate fingerprint identify the matching router. Keep the original card to sign in after a factory reset. If you provision another image, keep its new card with that instance. Signing keys, lab credentials, provisioned firmware and factory images stay in the [build directory](development.md#build-directory). Do not share them or attach them to bug reports.

The [EFI loader](../tools/firmware.mbtx) extracts the heap-free MoonBit boot routine and its callees with `llvm-extract` and emits ARM64 code with `llc`. The [Rescue build](../tools/firmware.mbtx) takes the ARM64 COFF object from each MoonBit library and links it with the freestanding [runtime adapter](../platform/efi/rescue/runtime.c). With the pinned SDK, the generated `main` initializes managed values before the adapter calls `openlepus_main`. The HTTP probe, media tests and Rescue exercise this entry on the emulated board.

## Boot and update rules

The [board layout](../libs/model/rescue/layout.mbt) records the confirmed slot in sector 8. Sector 9 requests a one-time boot. The firmware consumes that request before handing control to Linux. A successful trial must be confirmed within 90 seconds. Otherwise the system reboots into the previous confirmed slot. This deadline is independent of the 30-second network settings trial.

A factory reset clears saved wired and Wi-Fi settings. It preserves the device identity and both system slots. On the direct U-Boot image, files in `/data` also survive a reset. If the router cannot mount that partition, it reports the failure and leaves the partition untouched.

| Offset | Direct U-Boot | EFI |
| --- | --- | --- |
| Below 1 MiB | Partition table, boot records, board identity | Partition table, boot records, board identity |
| 1 MiB | 16 MiB persistent data | 16 MiB EFI system partition |
| 17 MiB | 32 MiB settings | 32 MiB settings |
| 49 and 97 MiB | 48 MiB each for A and B | 48 MiB each for A and B |
| 145 MiB | End of disk | 48 MiB recovery slot |

The [media parser](../libs/model/rescue/media.mbt) reads the four 16-byte partition records at byte 446 of the legacy MBR as specified in [UEFI 2.10, section 5.2.1](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html#legacy-master-boot-record-mbr). Sector positions, slot limits and image markers are OpenLepus board choices.

The [update builder](../tools/image.mbtx) produces two distinct formats.

- `.olst` contains an RSA signature over a complete `OLST` slot image with a header, kernel and padded initramfs. The [EFI update path](../services/firmware/legacy.mbt) stages the payload in the guest's volatile filesystem, verifies the whole file and copies it in blocks. Staging still requires space for the full payload. Direct slot images also have an `OLIM` marker, component hashes and a release label.
- `.olup` contains an RSA-signed `OLUP` manifest and the exact direct-boot slot bytes. The [streaming reader](../libs/model/rescue/stream.mbt) checks each 128 KiB block against an ordered SHA-256 digest. A partial final block uses its actual length. The [firmware service](../services/firmware/update.mbt) writes the inactive slot and requests a trial only after verification.

The direct layout uses the `OLRCvirt-a64` marker. Unsupported media must be recreated from a fresh image. Renaming a package does not convert it. Signature checks cover update packages. Secure Boot, rollback protection against older signed releases and physical flash recovery are outside the verified scope.

### Time spent verifying a slot

Before `booti`, the [U-Boot sequence](../platform/uboot/ab.env) verifies SHA-256 over the entire kernel and padded initramfs on every attempt. A mismatch rejects the slot. The [fallback tests](../tests/e2e/fallback.test.mjs) check the reported digests against independently hashed damaged data, including a change to the final archive byte.

The [pinned U-Boot](../tools/uboot.sha256) enables ARMv8 crypto but routes `hash -v` through Mbed TLS. Its compact C loop bypasses the existing ARMv8 transform. The [direct and recovery builds](../tools/firmware.mbtx) use a [block adapter](../platform/uboot/sha256.patch) to select the transform when the CPU advertises SHA2. Other CPUs use the unrolled C loop. Mbed TLS keeps the byte count, handles partial blocks and finalizes the digest in both cases.

Use the [forwarding test](testing.md#first-forwarded-round-trip) for end-to-end timing. Add the two read-to-verified intervals **within each boot** before computing percentiles. The [fallback tests](../tests/e2e/fallback.test.mjs) compare firmware-reported digests with an independent client after damaging disposable media. Do not link U-Boot's GPL-only objects into an Apache-licensed host test or its runtime. The former native hash microbenchmark is retired; its timings are not interchangeable with whole-boot observations. Measure a physical board separately.

## Diagnose a router and regain access

Open **Network diagnostics** below the WAN readings. The heading flags current faults even when collapsed. The advice changes as the router recovers, leaving open panels and drafts in place. Each row shows the age of the device observation. An expired result or an unknown time leaves the check unverified. A gateway reply verifies the next hop only. If local DNS works but upstream queries fail, check the WAN address and resolver in wired settings, then retry a lookup from a client. With no recent upstream query the result can remain unknown. Service checks report readiness. Settings storage reports the latest save or recovery state without writing to the disk.

On an installed system, select **Show update and restart options** to open **System update** on this page. Finish pending network and system trials first and wait for writes to complete. Select **Restart device** and review the interruption before choosing **Confirm restart**. Saved settings survive.

Leave the page open. The dashboard reports the request and waits for the device to reconnect. It verifies a new boot from a fresh controller snapshot. A lost connection or a restarted Web manager alone cannot confirm it. Other open pages report the new boot independently. If the result times out, check the wired connection before taking another action. The browser never repeats the command on reconnect.

If the dashboard stays offline, check the wired connection and the last confirmed LAN address. An unconfirmed trial may have rolled back. On the direct U-Boot image, firmware starts **Web Rescue** automatically if it cannot load a valid system. A manager outage alone does not start Rescue.

1. Use the isolated recovery link. On the virtual board, set the directly attached client to `10.0.2.20/24` and open `http://10.0.2.15/` in the browser. In the emulated lab, use the supplied loopback port for that page. Keep this HTTP link isolated and never enter the dashboard password there.
2. Read the disk diagnosis. Default firmware is read-only. On [provisioned recovery firmware](#offline-installation-and-browser-repair), use the separate device approval code and a signed system package to repair a supported disk. Repair preserves settings and identity.
3. After Linux returns, reconnect at the saved HTTPS address and check the active system and network readings. Confirm any system trial before the deadline.

The [EFI loader](#efi-recovery) uses Linux recovery slot R. The fixed pre-boot Web Rescue address applies to the U-Boot path.

## Reproduce the tests

Build the [guests and lab](testing.md#build-the-guests) first. Use the [system workflow](../.github/workflows/guest.yml) for the Ubuntu dependency list and the firmware's [Clang and LLVM build settings](../tools/uboot.args). Clang uses its integrated assembler and LLD links the firmware. The [linker script patch](../platform/uboot/llvm.patch) keeps BSS clear of the relocated U-Boot code.

U-Boot's own build uses Python 3 and its development headers. Firmware also needs SWIG, GnuTLS development files, unzip, device tree tools, mtools, sfdisk and EDK II for ARM64. Run the sections in order from the same shell. The commands keep firmware selection local to each test.

<a id="embedded-diagnostics-and-direct-upgrades"></a>

### Embedded diagnostics and A/B trials

For repeated builds with ccache installed, set `OPENLEPUS_UBOOT_CCACHE` to an absolute directory dedicated to U-Boot C objects. Leave it unset to build without ccache. Each build links the current EFI payload.

```sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$build_dir/qemu/bin:$PATH"
moon run tools/firmware.mbtx -- rescue
node --test tests/e2e/rescue.test.mjs
moon run tools/firmware.mbtx -- rescue --direct
moon run tools/image.mbtx -- factory --direct
moon run tools/image.mbtx -- update test-2 --direct
OPENLEPUS_UBOOT="$build_dir/direct.bin" node --test tests/e2e/rescue.test.mjs
OPENLEPUS_UBOOT="$build_dir/direct.bin" OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 \
  node --test --test-concurrency=2 tests/e2e/firmware.test.mjs tests/e2e/fallback.test.mjs
```

[Read-only diagnostics](../tests/e2e/rescue.test.mjs) distinguish missing, damaged, ambiguous and unrecognized disks. An initial probe reads a few sectors. Only a full read of the supported disk can report that every byte is zero. The [live Rescue view](reactivity.md#pre-boot-rescue) reports the result to open pages. Subscribing leaves the disk untouched. Both boot paths check the media and both languages. Standalone Rescue also exercises the heartbeat deadline and a third subscriber waiting for a free stream.

The same diagnostics run as an independent EFI application under unmodified EDK II. This build does not download, compile or link U-Boot. Set `firmware` to the host's ARM64 EDK II image (the Ubuntu workflow uses `/usr/share/AAVMF/AAVMF_CODE.fd`):

```sh
moon run tools/firmware.mbtx -- rescue --efi-only
OPENLEPUS_EFI="$firmware" node --test tests/e2e/rescue.test.mjs
```

The virtual firmware loads `rescue.efi` through QEMU's firmware configuration channel, independently of block storage. The suite checks missing and damaged system disks, both languages, browser assets and the live stream with no Linux boot. The application connects firmware controllers before locating media and opens SNP exclusively. It enables unicast and broadcast reception when the driver advertises configurable filters; a driver advertising no filters keeps its firmware defaults. This read-only virtual-machine check is a prerequisite for retiring the custom U-Boot path. Installation, repair, normal boot, signed updates and rollback still use their existing paths; physical-board recovery remains separately unverified.

### Independent EFI installer and licenses

After preparing the private factory media below, build and test the same offline installer under EDK II:

```sh
moon run tools/firmware.mbtx -- rescue --efi-only --media-test
OPENLEPUS_EFI="$firmware" node --test tests/e2e/media.test.mjs
moon run tools/firmware.mbtx -- rescue --efi-only --recovery
```

The offline suite checks authentication, malformed and ambiguous media, interrupted installation, activation order and repairs that preserve identity, settings and the confirmed slot. The offline fixture has no listener. `recovery.efi` combines normal direct-layout boot and the browser upload service. `direct.efi` combines normal boot and read-only diagnostics:

```sh
moon run tools/firmware.mbtx -- rescue --efi-only --direct
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/direct.efi" \
  node --test tests/e2e/rescue.test.mjs
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/direct.efi" \
  OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 \
  node --test --test-concurrency=2 tests/e2e/firmware.test.mjs tests/e2e/fallback.test.mjs
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/recovery.efi" \
  OPENLEPUS_BROWSER_INSTALL=1 OPENLEPUS_UPDATE=1 node --test tests/e2e/firmware.test.mjs
```

The independent boot entry uses the existing 145 MiB layout and consumes a pending request with flush and readback before trying an unconfirmed slot. It verifies kernel and initramfs digests before handing either to Linux through `LoadImage` and `LoadFile2`. Failed handoffs return to Web Rescue; no Linux recovery filesystem is needed. Images are authenticated by the existing signed installation/update paths; this does not add a separate secure-boot trust chain. The installed image's `OPENLEPUS_BOOT=uboot` argument remains a compatibility marker for the existing direct-layout ABI, even when EDK II supplies the external firmware. Installed-runtime migration remains under #228.

Each independent EFI build publishes `<image>.efi` and a matching `<image>.licenses` directory. Distribute both together. The [EFI notice](../platform/efi/NOTICE) records license choices; the directory retains upstream texts, package declarations and individual lwIP source notices. The [dependency inventory](firmware-licenses.md) describes the actual link boundary and remaining work. Writable applications contain device provisioning material and are published with mode `0600`; notices contain no provisioning data.

The [firmware tests](../tests/e2e/firmware.test.mjs) check confirmation after reboot, interrupted transfers, resets, damaged media and persistent data. The [fallback tests](../tests/e2e/fallback.test.mjs) boot separate disk copies in parallel, including a full 90-second trial with the manager unavailable. Both suites use the same [offline disk helpers](../tests/e2e/firmware-disk.mjs).

### Offline installation and browser repair

Keep the direct image and packages from the preceding section.

```sh
moon run tools/firmware.mbtx -- rescue --media-test
node --test tests/e2e/media.test.mjs
moon run tools/firmware.mbtx -- rescue --recovery
moon run tools/image.mbtx -- update test-2 --direct --pad-test
OPENLEPUS_UBOOT="$build_dir/recovery.bin" OPENLEPUS_BROWSER_INSTALL=1 OPENLEPUS_UPDATE=1 \
  node --test tests/e2e/firmware.test.mjs
```

The [offline tests](../tests/e2e/media.test.mjs) use temporary files. The [browser tests](../tests/e2e/recovery.mjs) use a per-board approval code and a disposable virtual disk. Installation requires a blank supported target or a matching interrupted installation. Repair preserves identity and settings and writes the inactive slot.

The browser tests use QEMU `blkdebug` to fail one write per disposable disk. If the installation receipt reaches disk but the first slot A write fails, both pages must show an incomplete installation. If the receipt write itself fails and the disk is still empty, a full scan must confirm it is blank. In both cases the tests check the failure on a second page and after reconnecting, verify that the partition table, boot records and first block are untouched, then retry the same package without rebooting. The retry must boot slot A and start Linux PID 1.

### Streaming memory checks

The two runs above use the same kernel and user space. In the first, Linux writes the standard package to the inactive slot. The second adds 12 MiB of padding to the compressed archive before signing `test-2`. It installs the original factory package, then uses the larger package for the Linux slot write and a separate browser repair. Both Linux trials require confirmation and another reboot. Run `moon run tools/image.mbtx -- update test-2 --direct` to restore the standard package.

The table shows one local run on ARM64 QEMU 10.0.13 with Chrome. Package sizes include the signature and manifest.

| Measurement | Standard | Padded | Test requirement |
| --- | ---: | ---: | ---: |
| Package size | 19,052,864 bytes | 31,638,848 bytes | Matches the verified length |
| Rescue operation | Install | Repair | Completes successfully |
| Rescue peak heap | 18,472 bytes | 20,067 bytes | Below 64 KiB |
| EFI upload buffer | 128 KiB | 128 KiB | Exactly 128 KiB |
| Linux manager peak resident memory | 2,412 KiB | 2,408 KiB | Below 12 MiB |

Rescue tracks runtime heap allocations separately from the upload buffer, the 128 KiB disk readback buffer and the network stack. Installation and repair exercise different paths, so the heap difference cannot be attributed to package size alone. Linux reports the manager's `VmHWM` after verification. This includes other requests in the same process and excludes the HTTPS proxy, kernel page cache and browser. These thresholds catch accidental whole-package buffering in the virtual lab. They do not predict total device memory use.

For an uncached kernel build with the full trial windows, enable `clean_kernel` and `full_trials` in the [ARM64 system workflow](../.github/workflows/guest.yml) and leave `compare_qemu` off.

### EFI recovery

Set `firmware` to the ARM64 EDK II image on your host. The Ubuntu workflow uses `/usr/share/AAVMF/AAVMF_CODE.fd`.

```sh
firmware=/usr/share/qemu/edk2-aarch64-code.fd
moon run tools/firmware.mbtx -- http "$firmware"
moon run tools/firmware.mbtx -- dns "$firmware"
moon run tools/image.mbtx -- factory --efi
moon run tools/image.mbtx -- update test-2 --efi
OPENLEPUS_EFI="$firmware" OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 \
  node --test --test-concurrency=2 tests/e2e/firmware.test.mjs tests/e2e/fallback.test.mjs
```

The [HTTP probe](../tests/http-probe/main.mbt) runs the parser on the host and in firmware. Its heap accounting covers requested runtime allocations only. The EFI suite exercises normal and one-shot boots, trial expiry, factory reset and repair through slot R. It checks both the selected slot and the arguments Linux received.

The [DNS probe](../tests/dns-probe/main.mbt) boots a separate EFI application without a network interface. It runs the same [wire cases](../libs/model/service/dns/firmware_test.mbt) as LLVM and Wasm-GC. It checks the local IPv4 answer, NODATA for absent types and an empty parent, NXDOMAIN for a missing name, FORMERR for multiple questions, the recursion flag and UDP versus TCP size limits. A pass covers local parsing and answer generation only. For real UDP, TCP, DHCP and browser checks, run the [isolated Web Rescue profile](testing.md#dns-in-web-rescue). Firmware does not forward queries.
