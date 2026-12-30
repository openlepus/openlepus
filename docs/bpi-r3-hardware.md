# BPI-R3 hardware and media

For the wired release target, follow [first use and recovery](getting-started.md) and the [acceptance checks](first-release.md). The default [emulator build](testing.md#boot-from-a-virtual-microsd-card) has lab addresses and credentials. Never write it to physical media.

## Preserve the original board

Before changing the boot medium, record the board revision, working boot-switch positions, serial output and stock firmware version. Read the PCB labels when connecting a 3.3 V TTL adapter: adapter GND to board GND, adapter TX to board RX, and adapter RX to board TX. Leave the adapter power pin disconnected. Use 115200 baud, 8 data bits, no parity, one stop bit and no flow control. Power off before moving boot switches. Confirm physical switch positions against the board's documentation; the printed `ON` direction must not be assumed to mean `1` in a boot-source table.

Back up all accessible original flash partitions and configuration to a private directory. Record partition sizes, offsets, erase/page/OOB sizes, bad-block counts and ECC errors. Compare hashes on the board before and after capture with the host copies, and compare each partition with its range in the full-device capture. For NAND, retain a separate raw capture with OOB and its independently checked digest. Record any inaccessible media explicitly. These checks establish capture integrity; restoration requires a separate, device-specific procedure.

Keep raw backups, configuration, setup cards and identity files outside Git. A missing or blank factory area is a finding to investigate, not permission to overwrite it. Do not infer permanent MAC addresses from the stock running interfaces alone.

## First physical boot

The default Linux image joins the four RJ45 LAN jacks (switch p1–p4, `lan0`–`lan3`) to `br-lan`. They share one subnet, DHCP pool, DNS service and management address. The bridge keeps the MAC of `lan0` and uses one untagged default VLAN. Boot the matching kernel with bridge VLAN filtering enabled. WAN (p0) and the optional SFP port stay outside the bridge. All four jacks allow administration, so disconnect untrusted clients before booting. Avoid loops between LAN jacks.

Image builders select one uplink, LAN members, gateway identity and bridge name in the [wired image policy](../services/linux/ports/image.mbt). Use panel labels from the [board mapping](../services/linux/ports/r3.mbt). Rebuild the device image after changing the policy. Each jack can have only one role and the gateway must belong to the LAN. Verify nonstandard cabling on an isolated switch before connecting an uplink. The original U-Boot pair still identifies the board. Changing network settings in the dashboard leaves port assignments intact.

Use the jack nearest WAN for pre-boot recovery and compatibility with older images. Keep the peer isolated and its normal default route unchanged.

## Connected RAM smoke test

Use this check on a provisioned board with a known working TF boot path.
Leave WAN connected only if you trust every peer that can reach U-Boot.
Its TFTP receiver can be reachable before the Linux firewall starts.
Keep the management LAN on a dedicated link and check the host route
before transferring anything. No separate offline run is required.

1. Match the running HTTPS certificate to a trusted UART record. Record
   the build, boot session, confirmed settings and client lease. Wait for
   any pending settings trial to finish.
2. Stop at U-Boot over UART. Transfer a hardware FIT with its own
   initramfs to RAM over the dedicated link. Keep automatic execution
   off. Compare the byte count and SHA-256 reported over UART with the
   local file before booting. On mismatch, reset to the known TF image.
   Leave the saved boot environment and system partitions unchanged.
3. Check routing readiness over UART before opening the dashboard. Verify
   the certificate, candidate build, new boot session and unchanged
   settings. Reconnect to the status feed and check service health,
   the WAN lease and upstream DNS over UDP and TCP.
4. Match the client address and MAC to a live lease. Check local DNS on
   both transports. A unique lease name resolves to its address. After
   a cable swap, distinct active addresses can share a name. Expect
   authoritative NXDOMAIN for that ambiguous name until it is unique.

The running system can update leases on the TF state partition. Report
RAM boot separately from [fresh-media acceptance](first-release.md).

## First boot with local addresses

Use the generic `--tf-local` profile only on a board without verified factory addresses. A fresh state partition permits offline generation of local Ethernet addresses, device identity and a TLS key. Missing or corrupt established identity blocks startup. A provisioned image with known addresses contains private credentials and must stay private.

After [preparing the board emulator and kernel](testing.md#boot-from-a-virtual-microsd-card), build the shared [Compact SD layout](#compact-sd) in a private build directory and test only disposable copies.

```sh
moon run tools/build.mbtx -- arm64 device
moon run tools/image.mbtx -- device --tf-local
moon run tools/image.mbtx -- bpi-r3 --tf-local
OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-identity
OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-operations
```

Record the application build label from Network diagnostics alongside the source revision, profile, byte length and
full disk SHA-256. The short suffix identifies only the application.
The same executable can ship with different Web assets, kernel, firmware
or state. Verify the full image digest before writing media.

See the [operations test](../tests/e2e/host/bpi_r3/operations_test.mbt) for restart and reset. An interrupted fingerprint line requires a new capture.

### Compact SD

For a release installation, use the [factory A/B layout](#factory-identity-on-fresh-compact-media). It adds a second FIT and root to the nine partitions described below. The following commands build two single-system development variants. The Rescue variant also serves as the input to factory packaging.
Install the Ubuntu packages `libarchive-tools`, `squashfs-tools` and
`u-boot-tools`. The builder downloads the [pinned SD archive](../platform/boards/bpi-r3/compact-release.sha256)
from the [firmware prerelease](https://github.com/openlepus/openlepus-firmware/releases/tag/firmware-v0.0.1-rc.2)
on first use. It checks the archive digest even on cache hits, extracts
only the two boot stages and checks both [component digests](../platform/boards/bpi-r3/compact.sha256).
A mismatch stops the build.

```sh
moon run tools/image.mbtx -- device --tf-local
moon run tools/firmware.mbtx -- rescue --efi-only
moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue
moon run tools/image.mbtx -- device --tf-local --native-shell
moon run tools/image.mbtx -- bpi-r3 --tf-local --native-shell
moon run tools/e2e.mbtx -- bpi-r3-compact
```

For a [source rebuild](https://github.com/openlepus/openlepus-firmware/tree/cc05c447fa2e99c880e3dd4d8c5713569c5cae03),
run `make compact` and `make verify-compact` there, then pass its
`build/compact` directory after `--compact` in each board command. This
bypasses the download and retains the same component checks.

Under the build directory, `bpi-r3/tf-local-rescue-disk/sd.img` has a
separate read-only EFI Rescue and no maintenance shell.
`bpi-r3/tf-local-native-shell-disk/sd.img` enables local maintenance and
omits EFI Rescue. Both use a [FIT](../platform/boards/bpi-r3/compact.its)
at 64 MiB (p7) and a fresh 32 MiB state partition at 80 MiB (p8). Linux mounts
partition 9 at 112 MiB as a read-only SquashFS root (Zstd, 128 KiB blocks).
Restart and reset leave the root partition unchanged. FIT hashes cover the kernel and device
tree. U-Boot reads the compressed root once to check its SHA-256 digest
against the boot environment before starting Linux. On failure the Rescue
variant opens Web Rescue. This detects corruption without authenticating
the publisher. Verify the complete image before writing a fresh card.

The raw image occupies 491,520 sectors of 512 bytes. Check that the card
has at least that many sectors. The backup GPT belongs at the last sector
of the image, even on larger cards. Never truncate or expand the image
for physical media. The tests
inspect both images and boot a disposable copy of the Rescue variant
in the BPI-R3 emulator. Only disposable emulator copies are expanded to 256 MiB.

The native Shell build is for isolated maintenance only. Anyone with console access can use it without a password. Keep it out of release media.

#### Known issues

On one new 32 GB TF card, [U-Boot intermittently failed to read the environment or FIT](https://github.com/openlepus/openlepus/issues/328)
before Linux started, both on cold boot and on restart. Here `MMC(0)`
refers to the TF slot. The cause remains unconfirmed.

Compact firmware RC2 limits U-Boot SD reads to 25 MHz. The same card
passed seven unattended cold boots, a Web restart and a factory reset
with this change. Existing cards keep their installed firmware. If boot
fails, power off before switching to a known-good spare.

### First installation on Compact media

The [selection and range rules](../libs/model/rescue/compact.mbt) define
the installer contract. Default Compact diagnostics remain read-only. The
[virtual installer](firmware.md) uses a different disk layout.

Only accept a single matching BPI-R3 SD target. Verify the board, sector
size, both GPTs, expected partition identities and extents, and the
provisioned installer identity before opening it for writes. A larger
card alone cannot identify a target. Refuse missing, ambiguous, damaged
or unfamiliar layouts and keep diagnostics available.

| Destination | Allowed 512-byte sectors (inclusive) | Writer |
| --- | --- | --- |
| Installation receipt in p6 | 90112 | Rescue records the authorized package before writing either payload. |
| Boot selection in p6 | 90113 | The boot policy serializes installation, trial consumption and confirmation across boots. |
| Factory Rescue identity in p6 | 90116–90118 | On first boot only, Rescue writes its certificate and private key, then commits the identity header. |
| FIT in p7 | 131072–163839 | Rescue writes the matching package’s kernel and device tree. |
| SquashFS in p9 | 229376–262143 | Rescue writes the matching read-only root. |

Keep the GPTs, p1–p5, remaining p6, p8 and all other storage outside
installer writes. Linux owns state in p8. Preserve identity, calibration
and the independent Rescue image. Require explicit write
confirmation and the expected manifest binding the target, lengths and
digests. Verify each block before writing. For a single-slot lab kit, only a fresh installation or
a retry matching the durable receipt is eligible. Flush and read back
each record and verify both stored payloads before publishing Pending.

On reset, an explicit recovery request from the boot menu takes priority.
Missing, inconsistent or incomplete records and failed payload checks
also enter Rescue. For Pending, the boot adapter must persist and read
back Attempted before transferring control. On failure stay in Rescue.
Only the matching Linux trial can publish Confirmed after the intended
root mounts and the wired controller and management service are ready.
A reset before confirmation returns to Rescue. A valid Confirmed system
boots directly. Losing a browser connection never changes boot selection
or authorizes a reinstall.

#### Factory identity on fresh Compact media

The factory image reserves p10 (sectors 262144–294911) for a second FIT
and p11 (294912–327679) for a second root. The first nine partitions
retain their locations. This profile checks both GPTs before enrollment
and installation. It rejects the single-system lab layout. Keep the
previous card intact and start with fresh media. The single-slot installation
rules above still apply to private lab kits.

On a factory card, install into A first. To upgrade or repair a confirmed
system, select **Web Rescue** in the boot menu. On an isolated LAN, open
`https://rescue.local`, select a trusted BPI-R3 SD `.olup` file, check its
version and confirm **Repair and restart**. The package is unsigned.
Any client on that LAN can authorize a write. If interrupted, retry the
same file. Never upload an older single-slot system as an A/B update.

Rescue overwrites only the inactive FIT and root and their two records in
p6 (90112–90113 for A, 90114–90115 for B). It preserves p8 and the last
confirmed system. A trial starts once, after U-Boot verifies the package
components and reads back the consumed request. Linux confirms automatically
after mounting the intended read-only root and starting wired management.
Check the running version after restart. If Linux reaches PID 1 but cannot
confirm within 90 seconds, it requests a reboot. On the next boot an
unconfirmed trial falls back to the last confirmed system, or to Rescue
after a failed first installation. A hang before PID 1 may require a power
cycle. Rollback does not restore an older copy of shared settings.

For release packaging, start in a fresh private build directory at the
reviewed commit. Prepare the [virt tools and kernel](testing.md#build-the-guests)
and the [board build prerequisites](testing.md#boot-from-a-virtual-microsd-card).
Keep the same absolute `OPENLEPUS_BUILD_DIR` throughout. Run from the repository
root and stop on any error.

```sh
moon run tools/build.mbtx -- --jobs 6 kernel bpi-r3
moon run tools/build.mbtx -- arm64 device
moon run tools/image.mbtx -- device --tf-local
moon run tools/firmware.mbtx -- rescue --efi-only
moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue
moon run tools/image.mbtx -- release --tf-local --version v0.0.1
moon run tools/showcase.mbtx -- factory board
```

The board step supplies the FIT from `bpi-r3/tf-local-rescue-disk/sd.img`.
The release step replaces the development root with the versioned
`device-tf-local/root.sqfs`. Save its [startup profile](development.md#choosing-a-build-tool)
privately. Running the development step again would replace that root.
Factory packaging creates `compact-install` and `verification`. An interrupted
attempt can leave these directories behind. Preserve them for diagnosis and
use a fresh output location for a retry. Never distribute the template.

For an independent virtual test use `moon run tools/showcase.mbtx -- factory qemu`
in a separate build directory with its own prepared template. The factory
command replaces the private lab preparation and card steps. Never flash the QEMU image. The board outputs are
`verification/bpi-r3-sd.img` and `verification/compact-1.olup`.

Keep WAN disconnected and use a private wired link. The first boot enrolls
Rescue on the card. Linux enrolls separately in p8 after installation.
Compare each site's certificate fingerprint with its own SHA-256 value
on the trusted serial console. Stop if either differs. Back up only to
private storage. Never distribute a card that has been booted.

The initial marker permits retry after an interrupted enrollment. A
missing marker or damaged committed credential blocks HTTPS. Use another
fresh card for recovery and preserve the failed card for diagnosis.
Local [factory installation](https://github.com/openlepus/openlepus/issues/329#issuecomment-8218442064) and [32GB recovery](https://github.com/openlepus/openlepus/issues/329#issuecomment-8219280950) checks used unsigned test packages. Repeat acceptance on the exact downloads before release.

## Before physical use

Verify the manifest and card capacity. Read back the entire image range, including both GPTs. Skip unallocated space beyond the image. Preserve a known-good boot path. Never use the watchdog fault-injection image on hardware. A successful [emulated boot](testing.md#boot-from-a-virtual-microsd-card) cannot establish physical port mapping or cold-start reliability. Track those checks in [H1](https://github.com/openlepus/openlepus/issues/13).

### Read-only HTTPS on the emulated Compact card

For the MT7986 emulator only, provision a private [Rescue TLS identity](development.md)
and build the TF-local root, Linux kernel and Compact stages as above. Set
`OPENLEPUS_RESCUE_DHCP=1`, `OPENLEPUS_RESCUE_MDNS=1`,
`OPENLEPUS_RESCUE_TLS=1`, `OPENLEPUS_RESCUE_QEMU_R3=1` and
`OPENLEPUS_RESCUE_COMPACT=1` for the EFI build. Keep the Compact flag set
for the disk build. Never transfer this emulator RNG profile to hardware.

The Compact probe checks the protective MBR and both GPTs, including the
partition arrays at their original locations in the Compact image. Larger
media work without relocating the backup GPT. The FIT and SquashFS magic
checks identify candidate images only. They do not authorize installation.
A missing root or failed root digest takes the independent EFI path. To
inspect a healthy image, choose Web Rescue at the emulator boot menu.

On an isolated wired link, use DHCP and an mDNS-capable OS resolver with
no hosts overrides. Trust only the matching public certificate in a private
test profile, then open https://rescue.local. Verify the entire virtual card
digest before and after each diagnostic boot. Cold boot the healthy copy
again to check the normal path. Use ARM64 virt with the Compact profile
without the QEMU_R3 flag to check missing and ambiguous media separately.

### Browser installation on a personalized Compact card

For interactive Chrome and automated runs, see the [QEMU walkthrough](showcase.md).

Build the TF-local device, read-only Rescue and TF-local Rescue disk as
[above](#compact-sd). Use a new private absolute `OPENLEPUS_BUILD_DIR`
and `umask 077`. On Linux with OpenSSL, e2fsprogs and the board tools,
prepare one identity and matching unsigned installation package per device.

```sh
moon run tools/showcase.mbtx -- prepare
moon run tools/showcase.mbtx -- qemu
```

The [board workflow](../.github/workflows/guest.yml) runs the isolated
client scenarios. `exercise` installs from Chrome on an empty virtual card.
`fault` injects a sector write failure. `retry` boots a copy of that
interrupted card and retries the same package. `fallback` checks that an
unconfirmed trial returns to HTTPS Rescue without a write. `peer` connects
an independent ARM64 Linux client to each boot over a private Ethernet
link to check DHCP options and normal DNS. The browser uses a temporary
trust database with both site certificates, a private mDNS resolver and
a TAP interface in a fresh network namespace. Neither client needs a WAN.

After emulated acceptance, `moon run tools/showcase.mbtx -- board` builds
`verification/bpi-r3-sd.img` for physical evaluation. Only that image
uses the MT7986 hardware entropy adapter. The emulator exposes a different
register layout. Never flash `qemu-only.img`. Keep the entire build private.
The card contains TLS keys and a temporary lab MAC. Use a single isolated
device. Distribute the EFI notices with the private kit. Exclude the
private build directories and emulator image. The Compact package is unsigned.

Verify the kit digest over a trusted channel before importing `rescue.pem`
and `router.pem` as trusted sites in a disposable browser profile. Use an
mDNS-capable computer with an accurate clock. Write and verify the raw
image on a dedicated new TF card. Keep the original boot medium and
switch settings for recovery. Leave the GPT at the image offsets.

Open https://rescue.local on the wired LAN, choose `compact-1.olup`,
check the target and version, then confirm the disk write
and restart. Keep power connected. After restart, allow
the 60-second lease to expire. If necessary reconnect the cable and open
https://router.local. A closed tab can be reopened at the current origin.
If mDNS fails after Linux boots, https://10.42.0.1 can diagnose reachability
with the same router certificate. Record a hostname failure separately.
Never bypass a certificate error. Check the current state before retrying.
Only a matching package with an incomplete receipt and empty selection
can resume. Preserve the failed card and start with a fresh copy if a
trial was consumed. Physical acceptance remains pending.
