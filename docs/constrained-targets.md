# Storage and RAM on constrained targets

For the wired BPI-R3, keep the tested SD boot layout while reducing transfer
and write traffic. A 128 MB TF card has room for the programs. Boot firmware
and the partition map are separate constraints. None of the small cards
below are qualified for deployment.

## What consumes space?

The [builder](../tools/image.mbtx) checks the first seven GPT entries against
the reference card. BL2 and FIP remain at their firmware offsets. The
production partition spans 64–512 MiB. Linux, the compressed initramfs and
the device tree start at 64, 128 and 256 MiB. The 32 MiB state volume
starts at 512 MiB and holds confirmed settings and DHCP data. This keeps
fixed boot addresses and separates state from the programs. The tradeoff
is a minimum extent of 544 MiB plus the secondary GPT, even if the
executable shrinks. The builder also selects a 4 GiB logical disk.

This measurement uses the private production profile with disposable
identities on a local integration of [64b8ee7](https://github.com/openlepus/openlepus/tree/64b8ee7),
[the trial and DNS changes](https://github.com/openlepus/openlepus/pull/428)
at 401bb56 and the [proof and replay work](https://github.com/openlepus/openlepus/issues/429).
Repeat on the final artifact. See the [paired size procedure](freeze-measurements.md#reproduce-a-comparison).

| Measurement | Bytes | Interpretation |
| --- | ---: | --- |
| Stripped lepus | 4,782,296 | Seven service paths share one inode |
| Regular file payload | 8,774,231 | Median across three repacks, including lepus, PID 1 and 3,207,464 bytes for the nft stack |
| Raw CPIO | 8,781,824 | Includes headers and padding |
| gzip -3 ramdisk | 3,979,874 | Median before the 64-byte header, range 3,979,870–3,979,877 |
| ARM64 Linux Image | 8,425,480 | Separate from the ramdisk |
| Raw SD | 4,294,967,296 | Sequential bytes for a full raw copy |
| Whole card compressed with zstd -9 | 8,246,846 | One repack, excluding the separate map |
| Mapped data | 47,939,584 | 11,704 blocks of 4,096 bytes, including the full state volume |

These are overlapping measurements. The mapped count depends on the source
filesystem. It cannot predict flash-controller write amplification, erase
traffic or wall time. At a hypothetical sustained 20 MiB/s the transfer
alone would take about 205 seconds for a full copy or 2.3 seconds for the
mapped blocks. No physical write rate was measured.

## Reproduce the delivery comparison without a device

Follow the [hardware build](bpi-r3-hardware.md) first. Keep the archive,
map, image and setup material private. The current image includes a key.
Use the original sparse output before a copy or decompression can change
the allocation map. This example uses [bmaptool 3.9.0](https://github.com/yoctoproject/bmaptool/tree/v3.9.0)
and zstd 1.6.0. Run from the checkout root with a default build directory.

```sh
set -eu
umask 077
image=_build/bpi-r3/hardware-disk/sd.img
out=$(mktemp -d _build/map-check.XXXXXXXX)
bmaptool create -o "$out/sd.img.bmap" "$image"
zstd -q -9 -o "$out/sd.img.zst" "$image"
bmaptool copy --bmap "$out/sd.img.bmap" "$out/sd.img.zst" "$out/restored.img"
cmp "$image" "$out/restored.img"
sgdisk --verify "$out/restored.img"
```

The new file matched byte for byte and passed GPT verification. A reused
card can retain old data in skipped ranges. This experiment neither
sanitizes media nor verifies an interrupted installation. A larger physical
card needs a backup GPT at its actual end. Verify all extents, identity
and readback under the [physical procedure](bpi-r3-hardware.md#verify-before-writing-a-card).
Never infer write authority from a successful comparison.

## What stopped the small cards?

A disposable layout kept p1–p6 and the start of p7. It placed Linux at
64 MiB, the ramdisk at 74 MiB, the device tree at 79 MiB and state at
80–112 MiB. Both redundant U-Boot environments used the new sector offsets
and updated CRCs. GPT checks and payload comparisons passed for 128 MiB,
256 MiB and 4 GiB files. The space left for future ramdisks was only about
1.2 MiB. This experiment did not place a recovery image on the card.

With the same SD firmware in MT7986 QEMU, only the 4 GiB control reached
Linux, mounted p8 and served HTTPS. Both smaller files failed in BL2 while
reading FIP, before U-Boot could use the new offsets. A separate 2 GiB
file retaining the original eight extents failed at the same stage.
The 128 MiB and 4 GiB traces both resolved the first multi-block read to
byte 0x680000, using byte and sector addressing respectively. The smaller
guest reported an incomplete transfer.

A diagnostic rebuild of [MediaTek TF-A](https://github.com/mtk-openwrt/arm-trusted-firmware/tree/78a0dfd927bb00ce973a1f8eb4079df0f755887a)
reproduced the failure on the 256 MiB guest. The MMC layer interpreted
the standard-capacity card's CSD read block length as 15 (32 KiB).
Changing only the order of the four R2 response words in the MediaTek
driver gave 9 (512 bytes). The high-capacity path uses a fixed 512-byte
block. With the experimental BL2, all three sizes reached Linux, state,
HTTPS and routing readiness. This result covers the emulated controller.

## Does FIT help?

Compare [U-Boot FIT](https://docs.u-boot.org/en/latest/usage/fit/howto.html)
against three raw reads with the same Linux, ramdisk and device tree as
the production experiment above. Place one FIT at 64 MiB in a 16 MiB
slot, keeping state at 80 MiB. Only the last variant compresses Linux.
The ramdisk already uses gzip. FIT replaces its legacy 64-byte wrapper.

| 256 MiB guest | Boot payload bytes | Whole disk zstd -9 bytes | Mapped bytes | Seconds to routing |
| --- | ---: | ---: | ---: | ---: |
| Raw reads | 12,428,850 | 8,123,249 | 46,661,632 | 11.06 |
| FIT | 12,430,044 | 8,123,715 | 46,657,536 | 11.35 |
| FIT with gzip Linux | 7,665,060 | 8,295,297 | 42,635,264 | 9.16 |

Times are single host observations from QEMU launch to the routing log.
Count nonzero 4 KiB blocks plus the entire state volume for all three maps.
Each blank-file restore matched the source. Simulating a used card filled
with nonzero bytes left stale contents in skipped regions including recovery.
The map policy differs from the original sparse file measurement above.

All six FIT guests across the three sizes verified three SHA-256 hashes
and reached routing. Changing one kernel byte stopped U-Boot before Linux.
These hashes detect corruption without authenticating the publisher.
Gzip FIT saved about 4.5 MiB in the slot but slightly increased the
download. Keep the current release path pending physical boot, recovery,
persistence and peak memory tests. The experimental FIT staging address
is 384 MiB above the RAM base. Smaller RAM targets need their own load map.

## Physical small-card boundary

A separate [272c056](https://github.com/openlepus/openlepus/tree/272c056)
maintenance build used a board-specific 8,215,396-byte FIT. The nominal
256 MB card exposed 491,520 sectors (240 MiB). Both GPT copies and the
payloads matched the prepared file on full readback. Writing and syncing
took 22.92 s and direct readback took 14.77 s. The 256 MiB emulated twin
passed with identical partition contents. The emulator requires a
power-of-two disk size.

Exclude two early BootROM halts from qualification because the operator
reported possible SIM/TF slot confusion. On a confirmed TF cold start
the original experimental BL2 ran and DRAM passed. Primary GPT loading
did not succeed. The fallback CMD17 timed out at byte `0x077ffe00`,
512 bytes before **half** the physical capacity. The actual final
sector starts at `0x0efffe00`. FIP initialization failed before U-Boot
or FIT. This is earlier than the
[physical U-Boot environment failure](bpi-r3-hardware.md#tf-cold-start-qualification).

A file-only rebuild used OpenWrt's mkimage settings and matched the
reference BL2 header. On a disposable 2 GiB SDSC guest, invalidate only
the primary GPT signature to exercise fallback. With a CSD maximum block
length of 1,024 bytes, the driver counted half as many blocks as the
512-byte GPT reader expected. The trace showed CMD17 at `0x3ffffe00`.
A second file-only build retained the capacity calculation, set the
transfer length to 512 with CMD16 and counted 512-byte sectors. CMD17
then read `0x7ffffe00` and boot reached Linux. The damaged guest did
not establish service readiness.

### Physical retest with 512-byte transfers

After the failed start, direct read-only comparison of all 251,658,240
bytes matched the original image including both GPT copies. Only BL2
was replaced (401 sectors starting at LBA 34). Full readback matched
again. The FIT, boot environments, FIP, state and GPT stayed identical.

Two consecutive physical cold starts on this card reached the wired
dashboard without serial input or a network load. BL2 reported a
1,024-byte maximum block and selected 512-byte transfers. Linux CSD
decoding independently agreed on that maximum and the capacity. U-Boot
reported `unable to read ssr` during initialization but both environment
reads succeeded. It read 16,046 sectors at LBA 131,072 and verified the
kernel, ramdisk and device tree. The [offline UART check](bpi-r3-hardware.md#replay-a-private-capture)
passed both captures.

On each start Linux matched both GPTs, p1–p7, the p8 extent and eight
provisioned interface addresses. An independent peer verified the LAN0
neighbor, certificate, system API, controller and storage. Chrome reloaded
fresh snapshots over HTTP/2 and HTTP/1.1 in both languages. The peer
still held an earlier lease during these checks. This evidence does not
establish fresh DHCP or lease continuity.

The replacement also changed the BL2 packaging. The original failure to
load the primary GPT has not been isolated to a single cause. This was
one maintenance build and one physical card. The 128 MiB, 256 MiB,
2 GiB and 4 GiB guests reached routing, but there is no physical 128 MB
result. Retain the existing production layout until a generic image,
recovery, persistent state and load behavior are qualified.

### Minimum geometry and the third cold start

The last state sector is LBA 229,375. With 512-byte sectors, 128 GPT
entries of 128 bytes each and the final header, the layout requires at
least **229,409 sectors (117,457,408 bytes)**. One sector less would
overlap state. Disposable files at that limit, 245,760 sectors (120 MiB)
and 250,000 sectors (128 MB decimal) passed GPT verification. Both header
and table CRCs, reciprocal header locations, protective MBR length and
all bytes from LBA 34 through the end of state matched the expected layout
or the 128 MiB reference payload. Each file had its own end-of-disk GPT.
Check the exposed sector count before preparing a specific card. These
file checks do not test a physical 128 MB card or its controller.

On the same 240 MiB card, closing the browser during a pool trial left
the original settings in place at the 37-second check. After the earlier
lease expired, the wired client acquired a fresh 3,600-second lease.
A confirmed pool change survived the third physical cold start. The
saved DHCP record passed CRC verification and contained the matching
address and MAC with 3,591 seconds remaining at second nine of the new
boot. The client, fresh dashboard snapshots and local DNS over UDP and
TCP agreed. Matching addresses alone cannot establish lease recovery.
The original pool was then restored and checked. Without any client
intervention, the observed lifetime increased from 1,807 to 3,591 seconds.
A fresh checkpoint at boot second 1,747 recorded 3,600 seconds for that
binding. The controller, UDP and TCP DNS, and both dashboard languages
over HTTP/1.1 and HTTP/2 agreed after renewal.

On this 2 GiB board, ten idle samples of Linux total minus available
memory ranged from 73,136 to 73,632 KiB. During 5.6 seconds of dashboard
navigation and reconnects, 23 samples ranged from 73,172 to 74,320 KiB.
Eight readable process rollups summed to 10,008 KiB PSS afterwards.
These measurements overlap and exclude bootloader staging. The highest
sample is a lower bound on peak use. Forwarding under load and the boot
memory peak still need separate measurements.

### Offline identity and Web operations in emulation

A separate test repackaged the [local TF profile](bpi-r3-hardware.md#first-boot-with-local-addresses)
with the experimental BL2 and a 7,711,624-byte gzip Linux FIT. The
128,000,000-byte file compressed to 8,337,759 bytes with zstd -9. Counting
nonzero 4 KiB blocks plus the entire state extent gave 42,680,320 bytes.
This count does not include erasing skipped blocks on previously used media.

A 128 MiB guest copy with the same payloads generated independent identities
on two fresh virtual cards and kept the first identity after a power cycle.
In English and Simplified Chinese, the dashboard retained a confirmed pool
on restart and restored defaults on reset. Both paths preserved the serial
ID and certificate fingerprint. The same Web checks passed on the standard
4 GiB raw layout. These are isolated guest results. Physical small-card
evidence above covers only the privately provisioned maintenance image.

### Compact TF with independent Rescue under load

A second comparison used the local TF profile at `dc9a015` with a separate
EFI Rescue image. Both layouts used the same experimental DDR4 BL2, stock
FIP, kernel, compressed initramfs, device tree, Rescue and initial state.
The gzip FIT occupied 7,732,036 bytes of a 16 MiB slot. The raw control
kept the reference offsets. Compare the two 4 GiB rows to isolate the
layout change. The smaller files also save the cost of compressing padding.

| Virtual media | Disk bytes | zstd -3 bytes | Mapped bytes |
| --- | ---: | ---: | ---: |
| Raw 4 GiB | 4,294,967,296 | 8,720,097 | 48,214,016 |
| FIT 4 GiB | 4,294,967,296 | 8,585,979 | 43,442,176 |
| FIT 128 MiB | 134,217,728 | 8,455,525 | 43,442,176 |
| FIT 128 MB | 128,000,000 | 8,455,337 | 43,442,176 |
| FIT minimum | 117,457,408 | 8,454,999 | 43,438,592 |

Map the GPT copies, firmware, redundant environments, payloads and all
32 MiB of state in 4 KiB blocks. Clip the final block to the file length.
At 229,409 sectors, counting the last 512 bytes as a full block overstates
the write by 3,584 bytes. These counts exclude controller write amplification.

On five disposable files from the minimum through 256 MiB, the test cut
the copy in BL2, environment, FIP, EFI, FIT, state and backup GPT in turn.
All 35 incomplete copies differed from the template. Each complete retry
matched the whole image hash and passed GPT verification. When reusing
files, a marker at 40 MiB survived a successful mapped copy in every case.
Use a separate erasure procedure if old data must be removed.

An instrumented BL2 reported the expected sector count at each doubling
from 128 MiB to 8 GiB and at 32 GiB. The 2 GiB CSD specified 1,024-byte
blocks. Calculate capacity before requesting 512-byte transfers on SDSC.
All eight reached U-Boot. At 128 MiB, corrupting the kernel, ramdisk or
device tree separately triggered read-only EFI Rescue before Linux.
English and Chinese status pages remained available. Writes returned
HTTP 405 and the disk hash stayed unchanged.

Each layout below ran on three fresh guests with 2 GiB of RAM. The order
rotated between rounds. Each run combined five Chrome reloads with
400 batches of eight unique DNS queries. Half used the device
resolver and half went directly through NAT. The independent WAN peer
saw the leased source and 1,600 forwarded packets with TTL 63 per run.
All 28,800 answers matched at the LAN client. Each browser retained its
boot session across reconnects.

| Layout | Median seconds to routing | Samples | Median used KiB | Highest observed KiB |
| --- | ---: | ---: | ---: | ---: |
| Raw 4 GiB | 13.80 | 32 | 87,682 | 93,032 |
| FIT 4 GiB | 12.13 | 34 | 86,764 | 89,144 |
| FIT 128 MiB | 12.08 | 30 | 89,170 | 92,684 |

Timing runs from emulator launch to the routing log. Memory is Linux
`MemTotal` minus `MemAvailable`, sampled over HTTPS during the workload.
Samples were up to 927 ms apart. These maxima are lower bounds on peak
use and exclude early boot. Across all runs, the highest observed RSS in
KiB was 4,376 for the network controller, 4,360 for the manager, 4,148 for
HTTP, 3,788 for DNS, 3,224 for DHCP and 3,088 for NTP. Shared pages overlap.

The compact layout saved 4,771,840 mapped bytes at equal disk capacity.
The memory ranges overlap. Both variants unpack the same initramfs.
Keep the reference builder while evaluating FIT on physical media.
The minimum RAM requirement remains unknown.

## Does a read-only root save RAM?

An isolated BPI-R3 experiment used [9312b71](https://github.com/openlepus/openlepus/tree/9312b71)
with a common Linux 6.18.67 kernel, DTB and PID 1 on fresh 128 MiB virtual
cards. Each guest had 2 GiB of RAM. The control FIT contained a gzip -3
initramfs. The alternative FIT contained just gzip Linux and the DTB.
Linux mounted partition 9 read-only by PARTUUID and ran `/init` directly.
The two 8 MiB slots at 64 and 72 MiB shared the previous 16 MiB extent.
The 32 MiB writable state partition still started at 80 MiB.

| Root | FIT bytes | External root bytes | Combined bytes |
| --- | ---: | ---: | ---: |
| initramfs | 7,776,440 | 0 | 7,776,440 |
| SquashFS gzip | 3,748,984 | 3,907,584 | 7,656,568 |
| SquashFS zstd | 3,748,984 | 3,526,656 | 7,275,640 |
| SquashFS xz | 3,748,984 | 3,047,424 | 6,796,408 |

SquashFS used 128 KiB blocks and a single decompressor. Each regular
file matched the original 8,896,512-byte CPIO archive's corresponding
file after extraction. All four configurations reached the dashboard.
Combined bytes exclude firmware, partition padding and state. The minimum
card geometry stayed the same.

The first read-only boot stopped when forwarding tried to write `/rules`.
The experiment redirected it to `/run/rules` and mounted temporary
filesystems on `/run` and `/tmp` with limits of 8 and 4 MiB respectively.
The normal manager still read all 545,558 bytes under `/www` at startup.
A separate zstd prototype read only the asset selected by each fixed Web
route on request. This changed the manager binary and reduced the compressed
root by 4,096 bytes.

Medians across three interleaved fresh boots per row follow. The first
sample followed TLS identity verification and volume discovery, before
opening the dashboard. The second came 500 ms after one reload. Used
memory is `MemTotal - MemAvailable`. Manager RSS and `Shmem` overlap other
accounting and should not be added to it. All memory columns are KiB.

| Root and asset policy | Used before | Used after | Shmem before | Manager RSS before | Wired ready (ms) | First page (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| initramfs, preload | 91,284 | 91,216 | 8,768 | 4,176 | 9,643 | 1,152 |
| zstd, preload | 76,360 | 78,084 | 68 | 4,232 | 9,171 | 1,149 |
| zstd, on request | 75,776 | 77,280 | 32 | 3,592 | 9,122 | 1,139 |

The clearest change was 8,700 KiB less shared memory with the same
manager. Deferring assets reduced median manager RSS by another 640 KiB
versus zstd with preload. Whole-guest readings varied substantially.
For example, zstd with preload ranged from 75,088 to 79,756 KiB before
navigation. These samples cannot establish peak RAM or minimum RAM.
Wired time runs from the emulator console observer to routing readiness.
Page time runs from Chrome navigation to fresh dashboard data. Emulator
timings cannot predict physical card latency.

A separate QEMU `sdcard_read_block` trace per variant counted unique
512-byte sectors in the two slots, including read-ahead. Before opening
the page, the control read 7,776,768 bytes. The zstd guests read
3,749,376 bytes of FIT plus 3,490,816 bytes of root with preload or
3,286,016 bytes of root on demand. With preload, 99% of the compressed
root had already been read. With deferred assets, the browser workload
touched another 199,680 bytes of root. SquashFS allowed cache reclamation
even when startup touched most of the image.

With zstd and the normal manager, isolated clients verified LAN and WAN
DHCP renewal, forwarded DNS, NAT, TTL decrement and recovery after ten
bursts of 40 cache misses against a 32-query upstream limit.

The external root falls outside the FIT component hashes. Overwriting
the first four bytes of the root on a disposable copy caused a kernel
panic before PID 1. The entire state partition remained byte-identical.
A release would need independent root integrity checks and a recovery
path that works when the root fails. The experiment did not exercise
physical media loss or change the supported image builder.

### What does checking the external root cost?

A follow-up paired the same Linux 6.18.67 kernel and experimental PID 1
with the local TF programs at `dc9a015`, the bilingual dashboard, fresh
state with initialized inode tables and independent EFI Rescue. The
manager read all 579,925 bytes under `/www` at startup. The 128 MiB
virtual card held either a 7,796,984-byte FIT with initramfs or a
3,748,984-byte FIT plus a separate zstd root.

Before starting Linux, the existing U-Boot read the compressed root
and compared its SHA-256 digest with a value in the boot environment.
On separate cards, flipping one bit at the start, midpoint or final
byte of the 3,538,944-byte root led to automatic EFI Rescue. Both
languages worked in Chrome, write attempts returned HTTP 405 and disk
hashes stayed unchanged. Manual Rescue on the intact image returned
to Linux with the original identity and certificate. This detects
corruption at boot. It cannot authenticate the environment or recover
from losing access to the card while Linux runs.

The following QEMU traces cover the external root slot up to the first
HTTPS measurements, before opening Chrome. Total bytes include repeat
reads. The control bypassed the root digest to isolate Linux reads.

| SquashFS block | Root bytes | Unique bytes without check | Total without check | Total with check |
| --- | ---: | ---: | ---: | ---: |
| 128 KiB | 3,538,944 | 3,499,008 | 4,266,496 | 7,774,720 |
| 16 KiB | 3,878,912 | 3,577,856 | 4,448,768 | 8,268,288 |

Smaller blocks increased both image size and read traffic here.
With 128 KiB blocks, the checked boot and Linux startup read
11,525,632 bytes across FIT and root slots. The initramfs control read
7,798,784 bytes. Linux can reclaim cached file pages even if startup
touches most of the compressed root.

Separate fresh boots repeated the concurrent DNS, NAT and five Chrome
reloads above. Each row represents one run per root. The memory limit
applies to Linux alone. The emulator and boot firmware had 2 GiB.

| Linux RAM | Lowest observed MemAvailable with initramfs (KiB) | With checked SquashFS (KiB) |
| --- | ---: | ---: |
| 96 MiB | 25,644 | 32,736 |
| 128 MiB | 58,576 | 63,600 |
| 2 GiB | 1,960,204 | 1,962,840 |

All six runs returned the expected 3,200 answers each. The lower
shared-memory footprint helped at the tighter limits. Sampled minima
can miss short peaks. Retain initramfs for the wired BPI-R3 baseline
while runtime media loss and physical recovery remain unverified.
The boot check uses scratch space above the two smaller limits, so these
runs cannot establish a minimum board RAM size.

## Resource decisions for future boards

- **Router.** Measure boot, idle, forwarding under load, DNS saturation,
  management reconnect and recovery. Track minimum available RAM, peak
  per-role PSS, queue limits, client latency, packet loss and OOM events.
  On the isolated [84df46e](https://github.com/openlepus/openlepus/tree/84df46e)
  maintenance RAM boot, three idle samples two seconds apart showed
  73,208–73,256 KiB total minus available. Eight readable process rollups
  summed to 9,856 KiB PSS in one sample. These overlap. A 2 GiB development
  board at idle cannot qualify a 128 MiB RAM target.
- **Read-only software.** [OpenWrt](https://github.com/openwrt/openwrt/blob/main/config/Config-images.in)
  offers compressed filesystem choices. Compare [SquashFS](https://docs.kernel.org/filesystems/squashfs.html)
  and a small bootstrap against the current RAM root on real media. Measure
  decompression, first access, memory pressure and the impact of losing
  the card during operation before moving any forwarding dependency to it.
- **Board-specific packaging.** [Buildroot](https://buildroot.org/downloads/manual/manual.html)
  describes genimage layouts and graph-size package accounting.
  Keep the boot offsets, capacity class, recovery space and state budget
  explicit for each target. [Yocto](https://docs.yoctoproject.org/dev/dev-manual/bmaptool.html)
  uses block maps for image transfer. Verify both the map and the device.
- **Industrial controller.** [Mender](https://docs.mender.io/operating-system-updates-yocto-project/overview)
  separates durable data from system images. Inventory settings, calibration,
  leases and logs separately. Bound log retention, measure bytes written
  per day and test interrupted writes, read-only failure and recovery
  on expendable media. Keep time-critical control deadlines independent
  of a management restart. Any hard real-time or power-failure guarantee
  requires target-specific evidence. Upgrade layouts remain deferred.
