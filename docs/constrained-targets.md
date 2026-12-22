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
guest reported an incomplete transfer. This locates the first difference
without establishing whether the firmware, the emulated controller or a
physical card is responsible. Keep this distinct from the
[physical U-Boot environment failure](bpi-r3-hardware.md#tf-cold-start-qualification).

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
