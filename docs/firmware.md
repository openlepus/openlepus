# Firmware and recovery

The hardware pilot starts with new boards and fresh media. These experiments exercise installation, signed A/B updates and recovery on disposable QEMU ARM64 `virt` disks with 512-byte sectors. Keep every guest isolated. Pre-boot HTTP runs on a restricted recovery network. Virtual-machine results do not qualify physical hardware or recovery after loss of an entire boot medium.

## Choose a boot path

The physical BPI-R3 TF image has a separate
[system-operation integration contract](tf-system-operations.md). Its
fixed-payload boot is not an installed A/B disk. The restart/reset and
signed-update gates below must not be assumed to apply to that board image.

| Path | System disk | Recovery |
| --- | --- | --- |
| Direct Linux boot | Temporary settings disk | The [network lab](testing.md) boots the kernel with a read-only SquashFS disk. |
| [Direct EFI](../platform/efi/rescue/boot.mbt) | 145 MiB | A standalone application verifies and boots A/B slots, or serves Web Rescue without Linux. The application must be loaded independently of a failed system disk. |
| [Legacy EFI loader](../platform/efi/loader/boot.mbt) | 193 MiB | Linux slot R supplies recovery. Loss of that disk also loses R. |

Reinstall earlier development images on fresh media with the matching loader. Both EFI paths boot a read-only SquashFS root from the selected slot on `/dev/vda3`. A separate 64 KiB SquashFS partition at sector 128 (`/dev/vda4`) supplies the device identity and update public key. Signed updates leave this partition intact.

The installed virtual device uses the native wired controller and service roles. Its `/sbin` role names are hard links to one OpenLepus multi-call executable; PID 1 is separate. The default production image includes no interactive shell. Production services and recovery do not depend on a shell. This virtual-board profile identifies its WAN and LAN by their test MAC addresses and does not provide a simulated radio. It is not a physical-board image.

The firmware regression suite also builds an explicitly named `direct-lab-reference` fixture to retain the simulated-radio and configuration-reset checks. It contains reference providers, is isolated from device images and is never shipped. Build it only for tests with `moon run tools/image.mbtx -- factory --direct --lab-reference` and `moon run tools/image.mbtx -- update test-2 --direct --lab-reference`. The normal factory and update commands always select the native device image.

The [image builder](../tools/image.mbtx) provisions identity, calibration data and an update public key outside the system slots. Every factory build creates a separate identity and [private setup card](testing.md#private-setup-card). Give the matching card to the owner offline and retain it to verify the certificate after reset. Keep signing keys, credentials, provisioned applications and disk images in the private [build directory](development.md#build-directory); do not attach them to reports.

The [build tool](../tools/firmware.mbtx) links ARM64 COFF objects with the freestanding [runtime adapter](../platform/efi/rescue/runtime.c). The generated MoonBit `main` initializes managed values before the optional boot policy and `openlepus_main`. Firmware services use standard UEFI protocols. No U-Boot source, object, assembly transform, library or custom firmware extension enters these applications. The [license inventory](firmware-licenses.md) records dependencies and notices.

## Boot and update rules

The [layout](../libs/model/rescue/layout.mbt) stores the confirmed slot in sector 8 and a one-shot request in sector 9. Direct EFI flushes and reads back the cleared request before attempting an unconfirmed slot. A trial must be confirmed within 90 seconds or Linux reboots into the previous confirmed slot. This deadline is independent of the 30-second network settings trial.

Factory reset clears wired and Wi-Fi settings while retaining identity and system slots. On the direct layout, `/data` also survives reset. An unmountable data partition is reported and left untouched.

| Offset | Direct EFI | Legacy EFI |
| --- | --- | --- |
| Below 1 MiB | Partition table, boot records, identity | Partition table, boot records, identity |
| 1 MiB | 16 MiB persistent data | 16 MiB EFI system partition |
| 17 MiB | 32 MiB settings | 32 MiB settings |
| 49 and 97 MiB | 48 MiB each for A and B | 48 MiB each for A and B |
| 145 MiB | End of disk | 48 MiB Linux recovery slot |

The [media parser](../libs/model/rescue/media.mbt) checks the MBR records described by [UEFI section 5.2.1](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html#legacy-master-boot-record-mbr). The extents and `OLRCvirt-a64` marker are OpenLepus board choices. Unsupported media requires a fresh supported image; renaming a package does not convert it.

The update builder produces two formats:

- `.olst` signs a complete `OLST` slot image containing the header, kernel and padded SquashFS root. The [legacy EFI updater](../services/firmware/legacy.mbt) stages and verifies the complete file. Direct slot headers additionally carry an `OLIM` marker, component hashes and release label.
- `.olup` signs an `OLUP` manifest and ordered SHA-256 hashes for the exact direct-layout slot bytes. The [shared streaming reader](../libs/model/rescue/stream.mbt) checks each 128 KiB block. A final partial block uses its actual length. The [updater](../services/firmware/update.mbt) requests a trial only after verification and writing.

Installation and update paths authenticate packages. The boot adapter verifies component digests; it does not add a separate Secure Boot trust chain or protection against older signed releases. The `OPENLEPUS_BOOT=uboot` Linux argument currently identifies the direct layout, including when EDK II supplies firmware. Its historical spelling does not imply a customer upgrade requirement: this project has no released customer installations.

The direct image verifies OLUP updates in the linked firmware service and does not include an OpenSSL executable. The legacy EFI OLST updater still invokes a separate OpenSSL verifier, which remains in that image. Installed Linux runtime migration is tracked in [#228](https://github.com/openlepus/openlepus/issues/228).

### Time spent verifying a slot

Before `LoadImage` and Linux handoff, the [direct adapter](../platform/efi/rescue/boot.c) verifies the full kernel and padded SquashFS root using unmodified upstream Mbed TLS SHA-256 under its Apache-2.0 option. A mismatch rejects the slot. The [fallback tests](../tests/e2e/host/firmware/fallback_test.mbt) independently hash damaged media and compare reported digests, including a change to the final archive byte.

Use the [forwarding test](testing.md#first-forwarded-round-trip) for whole-boot observations. Sum the two read-to-verified intervals within each boot before computing percentiles. The former U-Boot hash transform and native microbenchmark are retired. Their timings do not describe this path. Measure physical boards separately.

## Diagnose a router and regain access

Open **Network diagnostics** below the WAN readings. Each row shows observation age; expired or untimed evidence remains unverified. A gateway reply proves the next hop only. If local DNS works but upstream queries fail, check the WAN address and resolver, then retry from a client. Without a recent query, the result can remain unknown. Storage observations do not write to disk.

The Linux HTTPS dashboard also offers read-only snapshots. Select a view again when you need a new reading. These views remain separate from the live service-health observations above.

| View | What to inspect |
| --- | --- |
| Network probes | Enter a numeric IPv4 address for one echo probe, or a DNS name for an A or AAAA lookup. A blank DNS server uses the device's current LAN address. Results are explicit samples and are not retried automatically. |
| Processes | Process IDs, parents, known roles and resident memory. Missing role or memory information remains unknown. |
| Filesystem space | Total, free and available capacity. Available space accounts for blocks reserved by the filesystem. |
| Kernel diagnostics | Select a fixed kernel source, then choose **Read**. **Show last 20 lines** uses the same snapshot. Directory listings stop at 256 entries, and files above 64 KiB are refused. |
| Listening ports | Bound TCP and UDP sockets. A listening socket alone does not establish that a client can reach the service. |
| Interfaces, IP addresses, routes and neighbors | Kernel network observations. Each page shows up to 32 rows from the selected snapshot. Paging does not refresh it. |
| Installation media | A read-only diagnosis. Recognizing the layout does not verify image contents or enable update or repair. Check the [TF operation boundary](tf-system-operations.md) for the board image. |

An empty snapshot, a missing value and a failed read have different meanings. A dash marks an attribute the device did not report. If a read is unavailable, retry after the current request finishes. Compare observations with an independent client when investigating connectivity. The [maintenance command guide](../services/diagnostics/README.md) describes the corresponding local commands, which remain available in the optional console when the manager is down.

With the optional native console, run `version` to read the installed system label. It uses the same packaged label as the Web dashboard. Missing, unreadable or invalid metadata produces `OpenLepus (release unavailable)`. Raw board images can have no installed release label. Record the build's source revision and recipe alongside the label when reporting a problem. A system label does not identify the boot firmware or replace the source revision.

On an installed system, open **Show update and restart options**. Finish pending network and system trials and wait for writes before requesting restart. Leave the dashboard open: it verifies a new boot using a fresh controller snapshot. A disconnected browser or replacement Web manager cannot confirm a reboot. Other pages observe the new boot independently, and reconnecting never repeats the command.

If access does not return, check the wired connection and last confirmed LAN address. A failed trial may have rolled back. Direct EFI enters **Web Rescue** if it cannot boot a valid system. A manager outage alone does not start Rescue.

1. Use the isolated recovery link. On `virt`, configure the directly attached client as `10.0.2.20/24` and open `http://10.0.2.15/`. Tests expose only a loopback port.
2. Read the diagnosis. Default Rescue is read-only. A [provisioned application](#offline-installation-and-browser-repair) uses a separate approval code and a signed package for installation or repair. Repair retains identity and settings.
3. After Linux returns, reconnect at the saved HTTPS address, inspect the active system and confirm any trial before its deadline.

The legacy EFI loader uses Linux slot R instead of pre-boot Web Rescue.

## Reproduce the tests

Build the [guests and lab](testing.md#build-the-guests) first. The guest build includes the installed system programs. Install the Clang/LLVM, unzip, mtools, partition tools and ARM64 UEFI firmware packages used by the [system workflow](../.github/workflows/guest.yml). Set `firmware` to the external EDK II file installed on your host; Ubuntu CI uses `/usr/share/AAVMF/AAVMF_CODE.fd`. The examples were also exercised with `/usr/share/qemu/edk2-aarch64-code.fd` locally. Run these sections from the same shell:

```sh
build_dir=$(moon run tools/build.mbtx -- root)
export PATH="$build_dir/qemu/bin:$PATH"
firmware=/usr/share/AAVMF/AAVMF_CODE.fd
export OPENLEPUS_RESCUE_FIRMWARE="$firmware"
```

`rescue` now builds an independent `.efi` application by default. `--efi-only` remains an alias for existing callers. Every application has a matching `<image>.licenses` directory; distribute both together. The [EFI notice](../platform/efi/NOTICE) records license choices and retained upstream notices. Provisioned applications use mode `0600`. Notice directories contain no provisioning data.

<a id="embedded-diagnostics-and-direct-upgrades"></a>

### Embedded diagnostics and A/B trials

```sh
moon run tools/firmware.mbtx -- rescue
moon run tools/e2e.mbtx -- rescue
moon run tools/firmware.mbtx -- rescue --direct
moon run tools/image.mbtx -- factory --direct
moon run tools/image.mbtx -- update test-2 --direct
OPENLEPUS_DIRECT_EFI="$build_dir/direct.efi" moon run tools/e2e.mbtx -- rescue
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/direct.efi" \
  OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 \
  moon run tools/e2e.mbtx -- installed
```

The virtual firmware loads the application through QEMU firmware configuration, independently of block storage. The missing-disk case mounts no block devices, including no ESP or recovery disk. Tests fetch both languages and assets in Chrome, check missing/damaged/ambiguous media and exercise scans and live stream deadlines without Linux. An initial probe reads only metadata; only a requested full scan can establish that the supported disk is entirely zero.

The application connects firmware controllers, takes exclusive SNP ownership and enables unicast/broadcast reception where configurable filters are advertised. A driver advertising no filters retains its defaults. Writable and DHCP profiles select the dedicated adapter by MAC and count distinct SNP interfaces: multiple handles for the same interface are aliases, while two separate matching adapters are rejected. Physical firmware and recovery placement require separate qualification.

### Installed maintenance profile

The experimental installed shell-enabled factory image uses a separate `direct-maintenance` or `efi-maintenance` output and signing key. The signed system selects whether to include `/bin/lsh`. On 0.0.1 demo images that include it, press Enter on the UART to start a session without a username or password. Restrict physical access. No serial credential is provisioned. A shell-free update disables console input. Restoring a shell-enabled system restores direct access. Removing a hard link alone leaves the shell code in the multi-call ELF. Boot, networking, services, Web management and recovery must also work with Shell omitted.

For the isolated direct EFI guest, build the device programs and then run:

```sh
moon run tools/image.mbtx -- factory --direct --native-shell
moon run tools/image.mbtx -- update test-2 --direct --maintenance-installation
moon run tools/image.mbtx -- update test-3 --direct --maintenance-installation --native-shell
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/direct.efi" \
  OPENLEPUS_INSTALLED_MAINTENANCE=1 moon run tools/e2e.mbtx -- installed-maintenance
```

The corresponding EFI commands use `--efi` and an ARM64 EFI firmware selected through `OPENLEPUS_EFI`. These outputs and tests use virtual disks; installed profiles and physical boards still need their separate qualification.

The experimental development installation uses its own generated command catalog, interactive shell catalog and ELF. Create it with `factory --direct --development-shell`; it writes to `direct-development` with a separate signing key. Sign updates for that installation with `--development-installation`; append `--development-shell` to select the development executable, or omit it for a shell-free production system. The EFI equivalents use `--efi` and `efi-development`. Set `OPENLEPUS_INSTALLED_DEVELOPMENT=1` instead of `OPENLEPUS_INSTALLED_MAINTENANCE=1` when running the installed profile tests.

### Offline installation and browser repair

Keep the factory image, provisioning and packages created above:

```sh
moon run tools/firmware.mbtx -- rescue --media-test
moon run tools/e2e.mbtx -- media
moon run tools/image.mbtx -- update test-2 --direct --pad-test
moon run tools/firmware.mbtx -- rescue --recovery
OPENLEPUS_EFI="$firmware" OPENLEPUS_DIRECT_EFI="$build_dir/recovery.efi" \
  OPENLEPUS_BROWSER_INSTALL=1 OPENLEPUS_UPDATE=1 moon run tools/e2e.mbtx -- firmware
```

`media-test.efi` is an offline fixture with no listener. `recovery.efi` combines normal A/B boot and the browser installer. Installation requires a blank supported target or an identical interrupted installation. Repair writes the inactive slot and preserves settings, identity and the confirmed slot.

The offline `media` suite runs the same files as both CI groups combined. The first group checks [authentication and ambiguous media](../tests/e2e/host/firmware/media_test.mbt) and [malformed input](../tests/e2e/host/firmware/media_refusal_test.mbt). The second keeps each [interrupted retry](../tests/e2e/host/firmware/media_retry_test.mbt) and [slot repair](../tests/e2e/host/firmware/media_repair_test.mbt) sequence on one disposable disk. Browser tests use `blkdebug` to fail a receipt or first payload write. Two pages and reconnecting observers must agree on the resulting diagnosis, preserved metadata and successful retry without rebooting. Installation and repair then boot Linux and exercise signed trials and confirmation.

### Streaming memory checks

In one local independent-EFI run with ARM64 QEMU 10.0.13 and Chrome, installing a 19,809,280-byte factory package used 18,760 bytes of runtime heap. Repairing with a 32,395,264-byte padded package used 20,355 bytes. Both retained the 128 KiB upload buffer. The corresponding Linux update runs reported manager `VmHWM` values of 4,248 and 4,224 KiB. These observations are not a controlled package-size comparison.

Runtime heap stays below the 64 KiB limit and is counted separately from upload, disk and network buffers. Direct EFI verifies up to 16 MiB of kernel and 31 MiB of SquashFS in firmware-allocated pages. It releases the temporary filesystem copy before starting Linux. Firmware, `LoadImage` and Linux can allocate additional memory. The virtual tests do not establish total hardware RAM requirements. Restore the standard update with `moon run tools/image.mbtx -- update test-2 --direct` when the padded test is finished.

### EFI recovery

The legacy 193 MiB layout remains available for its separate Linux recovery slot:

```sh
moon run tools/firmware.mbtx -- http "$firmware"
moon run tools/firmware.mbtx -- dns "$firmware"
moon run tools/image.mbtx -- factory --efi
moon run tools/image.mbtx -- update test-2 --efi
OPENLEPUS_EFI="$firmware" OPENLEPUS_UPDATE=1 OPENLEPUS_RECOVERY=1 \
  moon run tools/e2e.mbtx -- installed
```

The heap-free [legacy loader](../platform/efi/loader/boot.mbt) uses `llvm-extract` and `llc`. The suite checks normal and one-shot boots, trial expiry, reset and repair through R. The [HTTP probe](../tests/http-probe/main.mbt) covers parser/runtime startup. The [DNS probe](../tests/dns-probe/main.mbt) runs the shared wire cases without a NIC. It does not prove network delivery; use the [Web Rescue DNS profile](testing.md#dns-in-web-rescue) for UDP, TCP, DHCP and browser coverage. Rescue does not forward DNS queries.
