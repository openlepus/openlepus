# Prepare a BPI-R3 hardware card

Track first-board acceptance in [H1](https://github.com/openlepus/openlepus/issues/13). Start with a fresh, removable microSD (TF) card and a wired client on an isolated bench. Keep WAN unplugged. Preserve the original NAND, NOR and eMMC; installing OpenLepus to onboard media is a separate decision after TF feedback.

The [emulator guide](testing.md#boot-from-a-virtual-microsd-card) describes the shared SD layout, pinned boot firmware and build prerequisites. Its default image contains lab Ethernet addresses and a short-lived identity. Prepare the hardware variant below for a physical board.

## Preserve the original board

Before changing the boot medium, record the board revision, working boot-switch positions, serial output and stock firmware version. Read the PCB labels when connecting a 3.3 V TTL adapter: adapter GND to board GND, adapter TX to board RX, and adapter RX to board TX. Leave the adapter power pin disconnected. Use 115200 baud, 8 data bits, no parity, one stop bit and no flow control. Power off before moving boot switches. Confirm physical switch positions against the board's documentation; the printed `ON` direction must not be assumed to mean `1` in a boot-source table.

Back up all accessible original flash partitions and configuration to a private directory. Record partition sizes, offsets, erase/page/OOB sizes, bad-block counts and ECC errors. Compare hashes on the board before and after capture with the host copies, and compare each partition with its range in the full-device capture. For NAND, retain a separate raw capture with OOB and its independently checked digest. Record any inaccessible media explicitly. These checks establish capture integrity; restoration requires a separate, device-specific procedure.

Keep raw backups, configuration, setup cards and identity files outside Git. A missing or blank factory area is a finding to investigate, not permission to overwrite it. Do not infer permanent MAC addresses from the stock running interfaces alone.

## Provision the hardware identity

Create a private file with eight distinct, nonzero unicast MAC addresses, one per line, in this order:

| Line | Device-tree target |
| --- | --- |
| 1–2 | GMAC0, GMAC1 |
| 3 | Switch p0, WAN |
| 4–8 | Switch p1–p5, LAN0–LAN4 |

Use verified permanent addresses where available. Otherwise generate and retain a stable, locally administered set for this board. This shell example generates such a set once; keep the same file across rebuilds. `noclobber` refuses to replace an existing file, and the image tool checks formatting, duplicates and multicast addresses before building.

```sh
umask 077
mkdir -p .local/hardware
(
  set -C
  for index in 1 2 3 4 5 6 7 8; do
    printf '02:'
    openssl rand -hex 5 | sed 's/../&:/g;s/:$//'
  done > .local/hardware/bpi-r3.macs
)
```

After setting up the [pinned nightly](development.md#moonbit-nightly) and the build prerequisites, run:

```sh
moon run tools/build.mbtx -- --jobs 6 kernel bpi-r3
moon run tools/build.mbtx -- --jobs 4 arm64 device
moon run tools/image.mbtx -- device --hardware
moon run tools/image.mbtx -- bpi-r3 --hardware .local/hardware/bpi-r3.macs
```

Relative to the [build directory](development.md#build-directory), the outputs are:

| Output | Purpose |
| --- | --- |
| `bpi-r3/hardware-disk/sd.img` | Private 4 GiB sparse raw card image |
| `device-hardware/setup.html` | Private bilingual setup card with the management URL and certificate fingerprint |
| `device-hardware/` | Provisioning files, including the private key; retain securely on the provisioning host |

The hardware variant sets all eight Ethernet addresses and creates a unique TLS key and a 365-day self-signed certificate. Rebuilding `device --hardware` replaces the provisioning identity; rebuild the dependent disk and hand out the matching setup card together. The emulator's `device/` and `bpi-r3/disk/` outputs remain independent. These commands create regular files and do not write block devices or the board's factory area. The image contains the OpenLepus DHCPv4 server and DNS forwarder.

## First boot with local addresses

The experimental `--tf-local` profile is for an isolated BPI-R3 with
**no verified factory Ethernet addresses**. Keep the provisioned profile
for boards with known addresses. This profile does not discover factory
partitions or change the original firmware or calibration. It uses the
standard 4 GiB SD layout. The compact FIT experiment is separate.

After preparing the [emulator tools and board kernel](testing.md#boot-from-a-virtual-microsd-card),
run these commands in a private build directory configured for the project.
They produce regular files and exercise two disposable guest copies.

```sh
moon run tools/build.mbtx -- arm64 device
moon run tools/image.mbtx -- device --tf-local
moon run tools/image.mbtx -- bpi-r3 --tf-local
OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-identity
OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-operations
```

The identity suite checks the unbooted disk against the production
archive. It accounts for every archive path, compares Web resources
with the build inputs and outputs, checks runtime credential links
and rejects unexpected files such as configuration backups. It also
checks the fresh state directory, verifies the unmounted filesystem and
requires zeros in free state blocks. The builder initializes every ext4
inode table in the staging file to avoid background initialization on
the card. The audit checks the initialization flag in each block group.
The [raw disk audit](../tests/e2e/host/bpi_r3/disk_test.mbt)
checks the protective MBR, both GPTs, pinned firmware, both boot environments,
kernel, packaged ramdisk and DTB. Unused space between these regions and
the state partition, including the reserved recovery area, must be zero.
The checks assume trusted build inputs. They cannot rule out hidden data in
allocated filesystem metadata or erase stale bytes on a reused card.

Under **Network diagnostics**, the restart and reset card shows the TF
application build. The default label is `dev-` followed by the first 16
hexadecimal digits of the stripped `lepus` SHA-256. To identify a specific
build, use `moon run tools/image.mbtx -- device --tf-local --version test-1`
in place of the device step above. This changes the prefix to `test-1`.
Use 1–23 ASCII letters, digits, dots, underscores or hyphens. Packaging
writes the label to `/etc/release`. The dashboard reads `tf_build` from the
network snapshot independently of slot and operation permissions.

Record the label alongside the source revision, profile, byte length and
full disk SHA-256. The short suffix identifies only the application.
The same executable can ship with different Web assets, kernel, firmware
or state. Verify the full image digest before writing media.

The template under `bpi-r3/tf-local-disk/` contains an explicit fresh
marker on p8. Only that marker permits initialization. The network owner
checks the board, SD partition and mount, obtains OS randomness and stages
a device ID, P-256 key and eight local unicast addresses. A synchronized
file replaces the marker by rename. The owner syncs the directory and
checks the record before publishing anything. A missing, truncated or
invalid identity prevents startup. The digest checks accidental damage.
Keep initialized media private and never clone it for another device.

The Linux order is eth0, eth1, wan and lan0 through lan4. A missing
optional SFP interface leaves its address reserved. U-Boot may use a
temporary address before Linux starts. The runtime directory under
`/run/device` supplies the certificate and key to HTTPS through symlinks.
A controller restart checks the existing files and active interfaces.
No setup card, password or Web account is generated.

The local TF profile limits kernel console output to notices and more
severe messages before mounting state. This keeps routine link messages
from splitting the certificate fingerprint on UART. Earlier boot messages
and the kernel ring buffer remain available. If the fingerprint line is
incomplete or interrupted, stop and capture another boot. Never accept a
reconstructed fingerprint as first-access evidence.

On an isolated bench, compare the full SHA-256 fingerprint on the trusted
serial console with the self-signed certificate at the initial wired
address before using the dashboard. The certificate covers 2020-01-01
through 2040-01-01 UTC independently of the router clock. Verify it again
after a restart. The [TF operations test](../tests/e2e/host/bpi_r3/operations_test.mbt)
checks a confirmed address pool, restart and factory reset in both Web
languages. Both operations preserve the ID and certificate. The reset
restores the original pool.

A separate case alternates a browser and independent DHCP clients across
four cold boots of the same virtual card. It rejects a reservation that
conflicts with a saved lease, switches languages while editing and
confirming a reservation, and checks the resulting address on the wire.
After release, the old DNS answer disappears and the address remains
reserved. The owner reclaims it and the dashboard shows the saved lease
after the next cold boot.

Independent fingerprint delivery without UART, physical qualification
and reuse from Web Rescue remain open.
Physical UEFI support is outside this profile.

### Compact SD

Use the same local-address kernel and userspace prerequisites above.
Install `bsdtar` and `mkimage` (Ubuntu packages `libarchive-tools` and
`u-boot-tools`). The builder downloads the [pinned SD archive](../platform/boards/bpi-r3/compact-release.sha256)
from the [firmware prerelease](https://github.com/openlepus/openlepus-firmware/releases/tag/firmware-v0.0.1-rc.1)
on first use. It checks the archive digest even on cache hits, extracts
only the two boot stages and checks both [component digests](../platform/boards/bpi-r3/compact.sha256).
A mismatch stops the build.

```sh
moon run tools/image.mbtx -- device --tf-local
moon run tools/firmware.mbtx -- rescue --efi-only
moon run tools/image.mbtx -- bpi-r3 --tf-local --rescue --compact
moon run tools/image.mbtx -- device --tf-local --native-shell
moon run tools/image.mbtx -- bpi-r3 --tf-local --native-shell --compact
moon run tools/e2e.mbtx -- bpi-r3-compact
```

For a [source rebuild](https://github.com/openlepus/openlepus-firmware/tree/364e78e56e21529f0419f1cc9dee845656a9cc9f),
run `make compact` and `make verify-compact` there, then pass its
`build/compact` directory after `--compact` in each board command. This
bypasses the download and retains the same component checks.

Under the build directory, `bpi-r3/compact-rescue-disk/sd.img` has a
separate read-only EFI Rescue and no maintenance shell.
`bpi-r3/compact-native-shell-disk/sd.img` enables local maintenance and
omits EFI Rescue. Both use a [FIT](../platform/boards/bpi-r3/compact.its)
at 64 MiB and a fresh 32 MiB state partition at 80 MiB. FIT hashes check
integrity without authenticating the publisher.

These commands create regular files for exactly 491,520 sectors of
512 bytes (240 MiB). The backup GPT uses the last sector. Do not truncate
the image or assume that every nominal 256 MB card matches. The disk tests
check the unbooted files. The 4 GiB guest tests exercise the raw layout.

### Optional native maintenance with local addresses

Use a separate card in a physically restricted lab. Anyone with UART
access can press Enter after Linux starts and run the maintenance commands
without a password. The default local TF build keeps UART log-only.

After the regular local build above, select the native console explicitly
for both the archive and disk. These steps create files and boot disposable
copies in the emulator.

```sh
moon run tools/image.mbtx -- device --tf-local --native-shell
moon run tools/image.mbtx -- bpi-r3 --tf-local --native-shell
OPENLEPUS_BPI_R3_TARGET=tf-local moon run tools/e2e.mbtx -- bpi-r3-production-uart
OPENLEPUS_BPI_R3_TARGET=tf-local-native-shell moon run tools/e2e.mbtx -- bpi-r3-tf-maintenance
```

The archive is `device-tf-local-native-shell/boot.cpio`. Its build label
uses the stripped `lepus-maintenance` digest. The separate disk at
`bpi-r3/tf-local-native-shell-disk/sd.img` starts with the same fresh
identity marker as the regular profile. Keep each initialized card private.

The [maintenance test](../tests/e2e/host/bpi_r3/tf_maintenance_test.mbt)
checks the command inventory, first boot, console exit and re-entry,
then HTTPS identity after reboot. Run `status` or `service status` to
inspect the device and `exit` to leave the console. This profile omits
BusyBox and the legacy shell. The independent EFI Rescue experiment
uses its own disk. Physical maintenance recovery remains unverified.

## Optional serial rescue console

Build a separate hardware TF card with a UART shell for maintenance when Linux has started and the Web interface is unavailable.

```sh
moon run tools/image.mbtx -- device --hardware --serial-rescue
moon run tools/image.mbtx -- bpi-r3 --hardware .local/hardware/bpi-r3.macs --serial-rescue
```

Pair `bpi-r3/hardware-rescue-disk/sd.img` with `device-hardware-rescue/setup.html`. This isolated demo image grants anyone connected to the UART a root shell without a password. Restrict physical access. The regular hardware TF image keeps UART log-only.

Connect as [described above](#preserve-the-original-board), then press Enter after Linux starts to open the root shell. Start the terminal capture at power-on for boot and live service output. From the shell, run `dmesg` for the kernel log, `ip link`, `ip addr` and `ip route` for current network state, and `ps -o pid,ppid,args` to identify processes.

For a service restart, identify its current PID and send `kill -TERM PID`. The executable path identifies the role, for example `/sbin/dhcpd` or `/sbin/network`. PID 1 replaces `manager` and `network`. The network controller replaces `httpd`, `dhcpd`, `dnsd` and `ntpd`. Target only the selected PID; the six names are hard links to the same ELF. Check the process list for a replacement. Where possible, also verify recovery from a wired client. Run `exit` when finished and press Enter for a fresh session.

The console starts under Linux PID 1. If boot stops before PID 1, capture the last serial milestone and follow the board boot procedure below. The standard TF image remains available at `bpi-r3/hardware-disk/sd.img` after building the rescue variant.

## Verify before writing a card

The hardware image enables the [single-stage watchdog](service-management.md#bpi-r3-watchdog) in PID 1. Keep independently verified recovery media available. The separate watchdog fault-injection image is for emulation only. Physical watchdog behavior remains unverified.

Install the pinned emulator and run the existing offline and LAN tests against private copies of the hardware candidate:

```sh
moon run tools/build.mbtx -- qemu bpi-r3
npm ci --prefix tests/e2e --ignore-scripts --no-audit --no-fund
OPENLEPUS_BPI_R3_TARGET=hardware moon run tools/e2e.mbtx -- board
```

The tests exercise automatic SD boot, the matching setup card, offline HTTPS access, DHCP leases, DNS forwarding, NAT, upstream loss and persisted settings across a restart. The CI job reuses the same cached emulator, kernel and firmware for both variants. Emulator results do not establish physical boot, electrical behavior, wireless support or eMMC installation.

The [hardware test](../tests/e2e/host/bpi_r3/dashboard_test.mbt) checks both GPT copies
on the 4 GiB image and on a disposable file extended to 8 GiB. It moves the
backup GPT to the end of that file, verifies the eight partition extents
and compares every byte from BL2 through the state partition with the
source. Check the actual card separately after any approved write.

After building the serial rescue variant, run `moon run tools/e2e.mbtx -- bpi-r3-serial` to check direct entry, shell diagnostics, Web manager replacement and exit on the virtual UART.

For diagnosis, create a private directory and set `OPENLEPUS_BPI_R3_LOG_DIR` to its absolute path when running the tests. The driver retains up to 131072 characters each of UART and emulator output in separate mode-600 files with a common random suffix. Keep these logs private; they can contain device identity and network data.

Check the image GPT and record its SHA-256 digest before hand-off. Keep the image, setup card and a short build-provenance note together in private storage. If compressed for transfer, record hashes of both the raw image and compressed file. Writing a card is a later step: identify the removable block device and its capacity independently before selecting a writer. Never select the host system disk or an onboard device.

## First physical boot

Use the LAN jack in the four-port block nearest the standalone WAN jack. On the inspected stock BPI-R3 this is `lan1`, switch p1; the mainline SD device tree names it `lan0`. Confirm the mapping on each unit with carrier observations. Keep the peer isolated and its normal default route unchanged.

With the board powered off, select the confirmed SD boot positions and insert the newly written TF card. Capture serial output from power-on to a new private log. Expect SD BL2, U-Boot, Linux, `init: ready pid=1` and `routing ready wan=wan lan=lan0`. Stop at the first failed milestone and retain the log before changing anything. Restore the recorded original switch positions with power off if the original boot path is needed.

Open the URL on the matching setup card from the wired peer, check the certificate fingerprint and open the dashboard without signing in. Record whether the peer obtained an OpenLepus DHCP lease, compare the observed lease and service state with the displayed data, then restart and repeat. Keep H1 open until this succeeds on hardware. A TF card, exact physical switch confirmation and this boot-to-Web check remain prerequisites even after all emulator tests pass.

## TF cold-start qualification

[SD1 #328](https://github.com/openlepus/openlepus/issues/328) tracks an
observed cold-start failure before Linux: U-Boot reports
`mmc fail to send stop cmd`, fails to load its environment and falls back
from the normal TF boot. The repeated failure remained after the backup
GPT was relocated to the larger card's end. Manual TF reads and boot, and
later UART/TFTP RAM boots, restored access. These results do not qualify
unattended cold startup or establish whether the card, timing or controller
initialization caused the failure.

On the same board, a 7.40 GiB spare with the archived
[0630f07](https://github.com/openlepus/openlepus/tree/0630f07) maintenance
image completed two consecutive unattended cold starts. Each serial trace
showed an SD cold reset, both environment reads, three successful payload
reads, Linux, state readiness and HTTPS. The wired peer verified the
certificate and system API both times. After the second start the legacy
WebSocket snapshot, client lease and UDP/TCP local DNS agreed. The original
card remains unqualified.

That older boot path left GMAC0 at the random U-Boot address. The other
seven Linux addresses matched. A separate RAM boot of
[84df46e](https://github.com/openlepus/openlepus/tree/84df46e) verified both
volatile U-Boot GMAC values, all eight Linux addresses and the peer's
LAN0 neighbor entry. It also passed HTTPS, SSE, lease and local DNS checks.
Repeat on the selected TF image without UART input or network boot before
accepting the current identity handoff.

A separate [compact maintenance experiment](constrained-targets.md#physical-retest-with-512-byte-transfers)
completed three consecutive unattended cold starts on one nominal 256 MB
SDSC card. It used a modified BL2 and a single FIT. Do not apply the
standard raw-read commands below to this layout.

Before moving to SD, the board booted from 128 MiB SPI-NAND. The
corrected dump, five named partitions and separate raw capture with OOB
passed a fresh offline integrity check. Factory was erased. A retained
private set of local addresses supplied the wired identity. Stock radio
initialization failed. NOR and eMMC were inaccessible from that system.
Leave all original media untouched.

The purchase record identifies v1.1. The PCB marking remained obscured.
The printed SD row reads A/B/C/D = 1/1/X/1. All four levers appeared
aligned and the serial traces confirmed SD boot. The first RJ45 LAN jack
beside WAN maps to switch p1 (stock lan1, mainline lan0). It carried
the wired peer at 1 Gbit/s full duplex with WAN disconnected. The tree
assigns p2 to lan1, but that interface was administratively down. The
second jack was not independently verified.

Despite early random-address warnings in U-Boot, all eight provisioned
Linux interface addresses and the peer's LAN0 neighbor matched on each
start. Both GMAC nodes had the expected address properties in the live
tree after the third boot. The [third cold start](constrained-targets.md#minimum-geometry-and-the-third-cold-start)
also exercised confirmed settings and a fresh lease. The archived spare
remains available. Re-entry into stock firmware was not tested in this
sequence.

### Replay a private capture

From the repository root, check a single complete capture from power-on
through routing readiness. Use `raw` for the three standard payload reads
or `fit` for the experimental single read with three component hashes.

```sh
moon run tools/e2e.mbtx -- bpi-r3-trace raw < "$UART_LOG"
```

The [offline check](../tests/e2e/host/bpi_r3/trace/main.mbt) accepts up to 512 KiB
on stdin and reports only the stage. It rejects missing or reordered
markers, repeated startup, recorded bootloader prompts, network boot
and failed reads. Keep captures local. Record physical power cycling,
card placement, candidate digest and the independent wired checks
separately. UART output alone cannot establish these facts.

### Pair local TF cold traces with wired certificates

For the [local-address profile](#first-boot-with-local-addresses), retain
a separate trusted UART log and the public leaf certificate seen by the
isolated wired client for each cold start. Verify the fingerprint on
each connection before using the dashboard. Export just the leaf as a
single PEM certificate. Keep these files private and never copy a key.
With both sets of regular files available locally, run the offline check.

```sh
moon run tools/e2e.mbtx -- bpi-r3-wired raw "$UART_A" "$LEAF_A" "$UART_B" "$LEAF_B"
```

Use `fit` only for experimental TF builds with the three FIT components
above. Each log must contain exactly one wired identity between PID 1
and switch readiness. Each PEM file must fit in 16 KiB. The check matches
the full SHA-256 fingerprint, device name, initial IP address, fixed
validity dates and self-signature. It rejects a changed certificate and
byte-identical UART logs. The command opens no connections and prints no
identifiers. Keep separate evidence of physical power removal, the same
card and image, and a successful authenticated HTTPS request on each boot.

### Diagnose an MMC stop failure

The stop error comes from U-Boot's multi-block read path when its following
CMD12 stop command fails. Capture the preceding MMC errors before changing
the partition table or application. A valid GPT cannot establish that the
controller reliably reads it. A software reset and a RAM-loaded kernel
also answer different questions from a physical cold boot.

Use the same board and boot firmware to compare the affected card with a
known-good, expendable spare. Retain the first failed serial milestone and
record the card, reset type and actual mode from `mmc info`. At an interrupted
U-Boot prompt, the following commands read the environment region into RAM;
they do not write the card:

```text
mmc rescan
mmc info
mmc read 0x44000000 0x2000 0x1
crc32 0x44000000 0x200
mmc read 0x44000000 0x2000 0x400
crc32 0x44000000 0x80000
```

These RAM and sector addresses apply to the current BPI-R3 SD layout.
Compare a CRC only after the preceding read succeeds and against the
matching archived bytes. Do not treat stale RAM after a failed read as
card data. Capture the first attempt separately: a rescan can change the
state that caused the failure. Never use `mmc write`, `saveenv` or installation
menu entries for this read-only comparison.

For command-level errors, the
[U-Boot diagnostic build](https://github.com/openlepus/openlepus-firmware/pull/1)
enables MMC error logging and explicit mode selection on a separate build.
Verify the selected mode with `mmc info`. The numeric argument to
`mmc rescan` does not establish a mode change when the firmware omits
`CONFIG_MMC_SPEED_MODE_SET`; an earlier bench attempt retained 50 MHz after
`mmc rescan 0`.

An [upstream BPI-R3 eMMC discussion](https://lore-kernel.gnuweeb.org/u-boot/175d490b-ce6e-4d03-a501-1fbab6d07d63@baylibre.com/T/)
describes similar high-speed errors. It concerns eMMC, not the TF card in
this investigation, and is not evidence for a TF fix. Keep card replacement,
actual mode selection and an instrumented driver as separate comparisons.

Accept a supported candidate only after at least two consecutive physical
cold boots reach offline HTTPS without UART selection or TFTP
injection. Independently verify DHCP renewal, local DNS, confirmed settings
and eligible saved leases after restart. Preserve original onboard media,
calibration and the original boot fallback throughout the check.

## Hardware image defaults

Fresh hardware images request a WAN DHCPv4 lease. Confirmed static settings
remain authoritative on restart. The default emulator image retains its
explicit static test subnet. A linked WAN with no responding server must
leave local DHCP and HTTPS access usable.

The card sets U-Boot's GMAC environment from the same private address file as
the device tree. Check all eight addresses after a cold boot on the board.
Emulator results alone cannot establish the physical U-Boot handoff.

The opt-in native maintenance image enters `/bin/lsh` when you press Enter and
provides the installed OpenLepus commands as hard links. It does not include
BusyBox. The regular image has a log-only UART and also omits BusyBox. The
frozen legacy serial-rescue image retains BusyBox, its applet links and `ldd`
until the replacement's independent recovery criteria are met. The installed
firmware reference path is a separate migration and still includes BusyBox.

## Executable paths

The hardware initramfs has one kernel entry at `/init` and one canonical
service ELF at `/sbin/lepus`. The latter contains the early networking and
recovery roles. This follows the [FHS system-binary convention](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/ch03s16.html).
Each role keeps its own process and the existing controller supervision.
There are no root-level `/router` or `/network` executables in this variant.

`/bin` contains early user commands and development command links. System
configuration is under `/etc`, transient sockets, PID files and locks under
`/run`, and the writable TF state partition is mounted at `/state`.
The current image does not require systemd. A later persistent root or
usr-merged layout must update role admission, executable identity checks and
recovery together. This image does not claim full FHS compliance.
