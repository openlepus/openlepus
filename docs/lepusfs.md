# LepusFS v0

LepusFS is an experimental read-only Linux filesystem for the immutable part of an OpenLepus router. Can grouping code and small files by **when the router needs them** reduce installed size without delaying the first forwarded round trip?

The [ARM64 experiment](https://github.com/openlepus/openlepus/issues/69) exercises embedded run-length records. This document specifies a separate block image. No released firmware reads this format. A writer and reader must agree on the [worked image](#worked-image) before testing the router workload.

## What to borrow from Linux

| Reference | Decision for OpenLepus | Cost to check |
| --- | --- | --- |
| [ROMFS](https://docs.kernel.org/6.18/filesystems/romfs.html) | Build offline. Keep a fixed header, one namespace and a reader with no allocator for disk blocks, journal or replay. | Replacing one file requires rebuilding the image. |
| [SquashFS](https://docs.kernel.org/filesystems/squashfs.html) | Pack small files and tails together. Allow an independent group to span several complete files. | A one-byte miss can decode an entire group. |
| [EROFS](https://docs.kernel.org/6.18/filesystems/erofs.html) | Sort names for lookup. Separate logical file offsets from physical payload locations. Allow raw storage alongside compression. | An uncompressed index consumes memory at mount. |
| [Linux VFS](https://docs.kernel.org/6.18/filesystems/vfs.html) and [SquashFS file operations](https://github.com/torvalds/linux/blob/v6.18/fs/squashfs/file.c) | Populate the page cache once for buffered reads, ELF execution and library mappings. | Account for both cached pages and temporary decode space. |

## MoonBit userspace

Design for a system built from MoonBit packages, with LLVM executables for ARM64 and a Wasm-GC dashboard. Keep ordinary ELF and Web files byte-for-byte intact. The kernel does not need to parse MoonBit objects or reconstruct relocations. A shared compression dictionary lasts for one group. It saves storage but gives separate processes no shared code pages by itself.

Keep PID 1 small and independently decodable. Keep the network owner and Web manager in separate processes so restarting management cannot interrupt networking. They start close together and share a toolchain, so try one compression group for both binaries. If a cold fault or a damaged manager group delays networking, split by process. A checksum failure affects every file in the group.

For MoonBit DHCP and DNS, first measure importable services linked once into the network owner where their privileges and restart behavior permit it. Where isolation is needed, compare one executable launched in separate roles against separate executables and a common ELF shared library. Compare the complete image including loader, relocations and runtime. A library shared across processes needs a stable ABI and ownership contract. Never share live managed objects between processes. Do not couple a file format revision to a compiler release.

### Physical order inside the image

The host supplies a manifest with path, type, mode, numeric owner, source or link target and packing class. Directory order is independent of packing. Within each class, sort paths by unsigned bytes, concatenate regular files, then cut at the row limit. Start each class on a new group. Assign a shared dependency to its earliest consumer.

| Order | Payload | Initial group limit | Reason |
| ---: | --- | ---: | --- |
| 1 | `/init` alone | 1 MiB | Start PID 1 without pulling in management code. |
| 2 | `/network` and `/router` | 4 MiB | Try a shared history for immediately started MoonBit code. |
| 3 | Remaining early ELF programs, musl and packet policy dependencies | 1 MiB | Keep repeated loader faults close together. |
| 4 | Immutable configuration and account files | 256 KiB | Keep small reads away from large executables. |
| 5 | Remaining HTTPS executable and libraries | 1 MiB | Preserve local access while the router starts. |
| 6 | HTML for all locales, CSS, SVG and JavaScript | 256 KiB | Reuse markup across translations. |
| 7 | Wasm-GC, then WebP in a separate class | 256 KiB each | Fetch only on demand. Keep non-ARM data out of the ARM64 filter. |

Store a group raw if compression would expand it. Record the complete path-to-class map, limits, tool versions, settings and epoch. Identical inputs must produce identical bytes. The limits are tunable packer choices. Keep the group descriptor independent of service names and startup policy.

### Host comparison

A host packing experiment used the [wired userspace at `db699ba`](https://github.com/openlepus/openlepus/tree/db699ba) with the pinned LLVM toolchain. The wired set contains 59 entries including the root, with 15,168,585 bytes of regular files. The subset keeps `/init`, `/network`, `/router` and `/www`, with 18 entries and 3,105,143 regular-file bytes. It approximates code sharing and cannot run a complete router by itself. Both exclude `/dev/console` and the device identity. Owners and timestamps are zero.

| Image, including index and 4 KiB padding | Wired (KiB) | Subset (KiB) |
| --- | ---: | ---: |
| SquashFS 4.7.5, XZ and ARM64 BCJ, 1 MiB, always use fragments | 4,988 | 884 |
| EROFS 1.9.4, LZMA level 6, 1 MiB dictionary, cluster and extent limits, fragments | 5,356 | 964 |
| v0, three programs concatenated and cut every 1 MiB | 4,972 | 852 |
| v0, independent `/init` and paired services as above | 4,852 | 736 |
| v0, all three programs in one 4 MiB group | 4,820 | 704 |

The v0 samples used XZ Utils 5.8.4, single-threaded LZMA2 preset 6, dictionaries equal to each group limit and CRC32. ELF used ARM64 BCJ with `lc=2, lp=2`. The HTTPS class contained nginx, libcrypto, libssl, libpcre2 and libz. Other ELF dependencies went into the early class. SquashFS omitted the export table. All three formats round-tripped paths, types, permissions, symlink targets and regular-file contents on the host.

Pairing the services saved 136 KiB (2.7%) against this SquashFS build. It made a cold read of either service require decoding 2,622,040 bytes. Including PID 1 saved only 32 KiB more and would turn its first miss from 110,112 into 2,732,152 decoded bytes. The separate PID 1 layout is the starting point for latency tests. These figures exclude the kernel, bootstrap and slot packaging. They establish neither boot speed nor a general compression advantage.

In the 19-group wired image, metadata occupies bytes 0 through 4095. The stored `/init` stream starts at 4096 and occupies 45,196 bytes. The next stream starts at 49,292 and occupies 568,116 bytes. Both services can use that same decode. The final 34,444-byte WebP group is raw. These positions come from descriptors and can change on every build.

## Image contract

All offsets count bytes from the image start unless specified otherwise. Integers are unsigned little-endian. Decode fields explicitly. All ranges are half-open. Widen before adding, multiplying or rounding. Reject values that exceed the limits before allocating memory or accessing the device.

```text
[64-byte header][N entries][G groups][strings][zero fill to 4096]
[stored group 0][stored group 1] ... [zero fill to 4096]
```

### Header

| Byte | Type | Field | Required value or meaning |
| ---: | --- | --- | --- |
| 0 | 8 bytes | magic | ASCII `LEPUSFS` followed by one NUL |
| 8 | u16 | version | 0 |
| 10 | u16 | header_bytes | 64 |
| 12 | u32 | flags | 0 |
| 16 | u32 | image_bytes | Padded length, at most 64 MiB and within the backing device |
| 20 | u32 | N | 1 to 4096 entries including root |
| 24 | u32 | G | 0 to 4096 data groups |
| 28 | u32 | strings_bytes | Exact length of the string area |
| 32 | u32 | logical_bytes | Total regular-file bytes, at most 256 MiB |
| 36 | u32 | metadata_crc | CRC-32 over `[0, data_start)` with these four bytes set to zero |
| 40 | u32 | epoch | Common file timestamp in seconds since the Unix epoch |
| 44 | 20 bytes | reserved | All zero |

Entries start at 64. Groups start at `64 + 32*N`. Strings start immediately after `24*G` group bytes. Round the end of strings up to 4096 for `data_start`, capped at 1 MiB. CRC-32 throughout means CRC-32/ISO-HDLC, with check value `0xcbf43926` for ASCII `123456789`. Padding bytes must be zero. A larger device may contain unrelated bytes past `image_bytes`. The filesystem never reads them.

### Namespace

Each 32-byte entry has the following fields in order.

```text
parent:u32  name_offset:u32  name_length:u16  mode:u16
uid:u32     gid:u32          size:u32         start:u32  reserved:u32
```

- The entry index is zero-based. Its inode number is index plus one. Root is entry zero, a directory with parent, name offset and name length all zero. Every other parent is an earlier directory. Maximum depth is 64 components.
- Sort non-root entries strictly by parent index and then name, comparing unsigned bytes with the shorter prefix first. Names contain 1 to 255 bytes. Reject NUL, slash, `.`, `..` and duplicate siblings. Binary search the parent range and then the name. Iterate in table order with synthetic `.` and `..`.
- The string area contains each entry's name followed immediately by its symlink target, if any, in entry order without terminators or gaps. Both offsets into strings are relative to the start of this area. Consume it exactly.
- `mode` contains the Linux file type and permission bits including sticky directories. Reject set-ID bits, unsupported types, unmappable IDs and nonzero reserved fields. Directory size and start are zero. Regular-file start is a logical byte offset. Empty files have start zero. For a symlink, start is the target offset in strings and size is 1 to 4095 bytes. Preserve absolute and relative targets verbatim, reject NUL and leave traversal to the VFS.
- Sort the nonempty regular-file ranges by start during validation. They must cover `[0, logical_bytes)` exactly once. A file may span groups. Distinct paths have distinct inodes. Reject input requiring hard links, holes, special files or extended attributes. Keep `/dev/console` in the bootstrap.

### Data groups

Each 24-byte descriptor has six fields.

```text
logical_start:u32  image_offset:u32  decoded_bytes:u32
stored_bytes:u32   codec:u32         raw_crc:u32
```

The first group starts at logical zero and physical `data_start`. Subsequent starts equal the preceding ends in both spaces. Both lengths are positive, with `stored_bytes <= decoded_bytes <= 4 MiB`. End exactly at `logical_bytes` and round the final physical end up to 4096 to obtain `image_bytes`. With no regular-file data, require `G = 0` and `image_bytes = data_start`.

| Codec | Stored bytes | Validation |
| --- | --- | --- |
| 0 | Raw | Equal lengths and `raw_crc` over the stored bytes |
| 1 | One independent XZ stream | Require XZ stream header byte 7 to equal 1 (CRC32) and `raw_crc = 0` |

The writer uses one LZMA2 block per XZ stream, optionally preceded by ARM64 BCJ at offset zero for code. Use the [kernel XZ decoder](https://docs.kernel.org/6.18/staging/xz.html) with CRC32 and a dictionary ceiling of 4 MiB. Check the stream header before decoding. The decoder also accepts streams without a checksum. Reject unsupported checks and filters. Require stream end, exact input consumption and exact decoded length. Reject truncation, concatenated streams, trailing bytes and stalled decoding. Never carry dictionary state across groups. Reject unknown versions, flags and codecs.

## Worked image

This example uses four entries, two raw groups and epoch zero. All IDs and reserved fields are zero. The strings at offset 240 are ASCII `ablb`. Zero-fill from 244 to 4096.

| Inode | Path | Parent index | Name offset and length | Octal mode | Size | Start |
| ---: | --- | ---: | --- | --- | ---: | ---: |
| 1 | `/` | 0 | 0, 0 | 040755 | 0 | 0 |
| 2 | `/a` | 0 | 0, 1 | 100644 | 3 | 0 |
| 3 | `/b` | 0 | 1, 1 | 100644 | 5 | 3 |
| 4 | `/l` | 0 | 2, 1 | 120777 | 1 | 3 |

The group descriptors at 192 and 216 are `(0, 4096, 4, 4, 0, 0x0204594b)` and `(4, 4100, 4, 4, 0, 0x39da1b3f)`. Store `AAAB` followed by `BBBB` and zero-fill to 8192 bytes. The metadata CRC is `0xdfebee5c`. SHA-256 of all 8192 bytes is `b0dee25497e6ca8a861803f4fe9c49df090f99536bcddeaf8caf15e4fc6672e5`.

Opening `/l` resolves to `/b`. Its first three bytes use one byte at image offset 4099 and two at 4100. The result is `BBB`. A read at file offset five returns EOF. Faulting the first page of `/a` must yield three A bytes followed by zeros, even though another file follows immediately in the decoded group.

## Kernel reader

Use [Linux 6.18 VFS](https://docs.kernel.org/6.18/filesystems/vfs.html) block-device mounting via `get_tree_bdev` with a read-only superblock. Reject attempts to make it writable. Bootstrap with a private, read-only virtio disk at image offset zero. Preserve the router's `/dev/vda` and identify the test disk by its assigned identity. Never assume a spare partition.

1. **Mount.** Bound the header against the device, copy the capped metadata, validate CRC, tables, ordering, strings, IDs, interval coverage and metadata padding before publishing the root. If the payload ends inside a 4 KiB block, read that final block to check its zero tail. Reject malformed metadata with `EINVAL`, unsupported features with `EOPNOTSUPP`, failed I/O with `EIO` and failed allocations with `ENOMEM`. Release partial state on every failure. Defer group reads to first use.
2. **Lookup.** Use the validated index for `lookup` and `iterate_shared`. Reuse one inode per entry with the normal inode cache. Resolve links through the VFS. Missing names return `ENOENT`. Expose no create, unlink, truncate or write path. Reads from a mounted system cannot mutate it. An interrupted read leaves the image unchanged.
3. **Read.** Give regular files `generic_file_read_iter`, `generic_file_readonly_mmap_prepare` and a `read_folio` implementation. Map the requested file range to logical bytes, binary-search the containing group, validate and copy each overlap. Stored groups need no sector alignment. Round device reads to enclosing blocks within the image, then pass only the indicated slice to the decoder. Clip to EOF before copying. Zero the rest of the folio before marking it up to date. A bad checksum, length or stream fails the read with `EIO` and leaves the folio invalid. Finish and unlock it exactly once on every path, following the [locking rules](https://docs.kernel.org/6.18/filesystems/locking.html).
4. **Execute.** Support read-only and executable mappings and private copy-on-write data segments. Reject shared writable mappings. Exercise the musl interpreter, a symlinked library and two processes using the same `.so`. Map only file bytes through the page cache. Never expose the whole decompressed group to userspace.
5. **Unmount.** Drain outstanding reads before releasing the per-mount workspace, index and backing references. No on-disk flush or replay is required. Writable state has its own durability rules.

### Ownership and memory

Use the same checked integer operations in the MoonBit host tools and kernel reader. Pass opaque pointers, bounded spans and scalar results through the [MoonBit FFI](https://docs.moonbitlang.com/en/stable/language/ffi.html). MoonBit owns format rules, lookup, group selection and range planning. The Linux adapter owns registration tables, inode and folio lifetimes, I/O, locks and XZ state. Keep kernel macros, structure layouts and user pointers behind that adapter. Only explicitly linked functions can be called by symbol. Verify the object has no userspace runtime dependencies.

Start with one reusable output buffer, one preallocated XZ decoder and a bounded 64 KiB input window per mount. Size the output from the largest validated group. Limit the dictionary to 4 MiB. A 4 MiB output plus 4 MiB dictionary and 1 MiB metadata already cost up to 9 MiB before input, decoder state, validation scratch, inodes and cached pages. Allocate before taking the decode mutex. Serialize misses, reuse only the last verified group and invalidate it before refilling. Copy the required slice before dropping the mutex. Never hold it while acquiring another filesystem folio. A single buffer can thrash when services fault concurrently. Measure that case before adding a second buffer or readahead.

## Storage and boot

Keep the [current layout](firmware.md#boot-and-update-rules) intact. The [virtual board](../libs/model/rescue/layout.mbt) has boot records and identity below 1 MiB, data or EFI storage at 1 MiB, settings at 17 MiB and two 48 MiB system slots starting at 49 and 97 MiB. EFI also has a recovery slot. The current [U-Boot path](../platform/uboot/ab.env) loads and verifies a kernel and a padded initramfs, then appends the device identity. A filesystem at an arbitrary unused offset would bypass the existing package contract.

| Location | Contents and lifetime |
| --- | --- |
| Small bootstrap initramfs | A static mount helper, console and essential mount points. Keep the appended identity available through the root switch. |
| Read-only LepusFS | Executables, loader, libraries, default configuration, static Web assets and empty mount points. Rebuild as a unit. |
| Volatile memory | Mount `/run`, `/tmp` and nginx temporary storage before services. Recreate subdirectories hidden by mounts. Use read-only bind mounts for the [wired identity](../platform/linux/wired-identity.list) on empty files pre-created under `/etc`. Preserve ownership and modes, including `0400` and UID/GID 65534 for `admin.users`. In the lab, restore [the initial Wi-Fi file](../platform/linux/device.list) under `/run/wifi` with mode `0600` after mounting tmpfs. Redirect resolver writes to volatile files. |
| Existing persistent storage | Keep settings on `/state`. Pre-create `/data` with mode 0700 for direct U-Boot and let the network owner mount it after wired readiness. Preserve the [board-specific paths](../apps/network/board.mbt) and factory reset behavior. |

### Loading order

The [wired init profile](../apps/init/main.mbt) rejects slot, boot medium and trial variables. Use direct Linux boot with `/network` for the initial measurements. Installed firmware currently uses `/lab`. Moving the wired profile to slots would require an explicit change to its boot contract.

1. In the isolated guest, supply a test kernel, bootstrap and independent read-only image. For an installed system, the firmware would first select a slot under the existing one-shot trial rules.
2. The bootstrap mounts the image under a temporary root, prepares writable mounts and identity, switches root and execs `/init` as PID 1. Keep temporary kernel mounts on the old root. Leave final `/dev`, `/proc` and `/sys` mounts to the existing init program. Preserve any trial state and deadline through this handoff.
3. PID 1 brings up loopback and starts the network owner and manager independently. Fetch their code through page faults. Keep the existing [startup dependencies](architecture.md#router-startup). Port detection can overlap settings recovery. Packet policy and LAN readiness precede DHCP, DNS and HTTPS. Forwarding also needs a default route.
4. After wired readiness, allow radio discovery, gateway checks and user-data mounting. Fetch dashboard assets on request. Avoid a full image walk, blanket decompression or waiting for a browser before forwarding.

### Firmware boundary

A possible later slot layout is a versioned descriptor followed by the kernel, bootstrap and one contiguous LepusFS extent, each starting on a 4 KiB boundary relative to the slot. The descriptor must bind each offset, length and digest to the intended slot payload. Reject overflow, overlap and out-of-slot ranges. Keep the image identical for A and B. Give Linux a read-only view bounded to the selected extent. The 64 MiB parser limit never overrides a smaller slot budget.

This would require coordinated changes to both loaders, signed update packaging, device installation, readback and Web Rescue. Preserve full payload verification before execution and count verification I/O even when subsequent decoding is lazy. CRC32 only detects accidental damage. Do not reinterpret existing `OLST` or `OLUP` media. Reject unsupported layouts before writing. Test either slot as the confirmed version, an interrupted inactive-slot update, a bad image and a failed trial. Require explicit confirmation within the 90-second system trial. If bootstrap fails after a trial request was consumed, reboot to the confirmed slot. Failure on the confirmed slot must trigger a recovery request or halt for recovery. Blind retries can loop. Keep Web Rescue independent of LepusFS.

## Acceptance tests

- **Host.** Check the worked image and exact SHA-256, repeated builds, an empty tree, maximum field values, out-of-range references, name collisions, directory cycles, truncated and corrupt groups and unsupported features. Recompute metadata CRC in structural negative tests so they reach the intended check.
- **Kernel.** Use [KUnit](https://docs.kernel.org/6.18/dev-tools/kunit/index.html) for adapter boundaries and error cleanup. In ARM64 QEMU compare lookup, directory continuation, `stat`, `readlink`, `pread`, EOF, executable mappings and concurrent faults against the source tree. Repeat after unmount and remount under memory pressure. Inject device errors. Verify a failed read never publishes bytes from another file.
- **Router.** Use one wired manifest on LepusFS, SquashFS and EROFS. Rebuild the same content as a gzip level 1 initramfs for an end-to-end baseline. The [normal wired build](../tools/lab.sh) uses uncompressed cpio and the [firmware package](../tools/virt-update.sh) has a larger lab manifest. Use matched CPU, RAM and disk settings. Measure a cold boot and a restart separately on one and two vCPUs. Record image and total packaged bytes, kernel delta, peak memory, decoded and requested bytes, cache misses, DHCP and DNS readiness, first HTTPS, dashboard readiness and the [first forwarded round trip](testing.md#first-forwarded-round-trip).
- **Decision.** Require equivalent behavior and a smaller complete package than the best suitable baseline. Report sample counts and p50/p95 over at least 20 starts per configuration. Reject a default switch if forwarding or recovery regresses or the peak memory cost exceeds the target board budget. Report emulation and hardware independently. An image-size win alone leaves the current boot path in place.
