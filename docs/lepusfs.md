# LepusFS v0

LepusFS is an experimental read-only Linux filesystem for the immutable part of an OpenLepus router. Its target workload is a set of MoonBit processes that run different roles from the same **multi-call binary**. The design aims to load the code needed for forwarding early and leave infrequent operations compressed until first use.

The [ARM64 experiment](https://github.com/openlepus/openlepus/issues/69) exercises embedded run-length records. This design gives one compressed image [two backing options](#image-backing). Linux can fetch ranges from a block device or keep the compressed bytes in RAM. Both decode files on demand. Neither path ships in the current firmware. A writer and reader must agree on the [worked image](#worked-image) before testing the router workload.

## What to borrow from Linux

| Reference | Decision for OpenLepus | Cost to check |
| --- | --- | --- |
| [ROMFS](https://docs.kernel.org/6.18/filesystems/romfs.html) | Build offline. Keep a fixed header, one namespace and a reader with no allocator for disk blocks, journal or replay. | Replacing one file requires rebuilding the image. |
| [SquashFS](https://docs.kernel.org/filesystems/squashfs.html) | Pack small files and tails together. Allow an independent group to span several complete files. | A one-byte miss can decode an entire group. |
| [EROFS](https://docs.kernel.org/6.18/filesystems/erofs.html) | Sort names for lookup. Separate logical file offsets from physical payload locations. Allow raw storage alongside compression. | An uncompressed index consumes memory at mount. |
| [Linux VFS](https://docs.kernel.org/6.18/filesystems/vfs.html) and [SquashFS file operations](https://github.com/torvalds/linux/blob/v6.18/fs/squashfs/file.c) | Populate the page cache once for buffered reads, ELF execution and library mappings. | Account for both cached pages and temporary decode space. |

## MoonBit userspace

### Executables and roles

Store one ordinary ARM64 ELF per service family. Start each independently supervised role in its own process. The following paths describe the experimental profile. The current wired image still starts `/network` and `/router` and runs dnsmasq for DHCP and DNS.

| Executable | First argument | Process owner and lifetime |
| --- | --- | --- |
| `/init` | None | PID 1 stays small and independently decodable. It supervises the network owner and manager separately. |
| `/sbin/lepus-net` | `network` | PID 1 starts the sole network controller. It reconciles configuration and owns service lifecycles. |
| `/sbin/lepus-net` | `dhcp` or `dns` | The controller starts each MoonBit worker when its prerequisites are ready. A worker restart preserves the other role and its state. |
| `/sbin/lepus-system` | `manager` | PID 1 can restart management while forwarding and network trials continue. |

The [current launcher](../apps/init/linux.c) passes only the program path. The experimental launcher must retain the executable, typed role and instance identity across starts and retries. Pass the role as `argv[1]` without a shell. Reject missing or unknown service roles before opening resources. Apply privileges per role and track the actual child PID. A role name alone confers no authority. Reap the old instance before replacing it.

Each ELF has one regular entry. Optional symlinks resolve to that entry and still require the role argument. A second pathname does not select a role. There is no on-disk dispatch table or hard-link requirement. Shared code is linked once per executable. Processes mapping the same inode can reuse clean file pages through the [Linux page cache](https://docs.kernel.org/6.18/mm/page_cache.html), with private heaps, stacks and modified data. Sharing XZ history between different files only reduces stored bytes.

Keep the manager in a separate ELF for the first trial. A damaged common group can prevent **all** roles that need it from starting, even with independent processes. Compare this layout with one executable for all service roles and with a separate ELF per role. Keep PID 1 separate in every case.

### Physical order inside the image

The host supplies a manifest with path, type, mode, numeric owner, source or link target and packing class. Directory order is independent of packing. Start each class on a new group. Within a class, sort paths by unsigned bytes and pack in order. Keep each service ELF in its own sequence of groups. Other files in the same class can share a group. Assign a shared dependency to its earliest consumer.

| Order | Payload | Initial group limit | Reason |
| ---: | --- | ---: | --- |
| 1 | `/init` alone | 1 MiB | Start PID 1 without pulling in management code. |
| 2 | `/sbin/lepus-net` | 64 KiB first, then 256 KiB | Read the ELF header in a small group and measure which pages the roles reuse. |
| 3 | Remaining early ELF programs, musl and packet policy dependencies | 1 MiB | Keep repeated loader faults close together. |
| 4 | Immutable configuration and account files | 256 KiB | Keep small reads away from large executables. |
| 5 | `/sbin/lepus-system`, then remaining HTTPS dependencies | 256 KiB for code, 1 MiB for libraries | Keep management faults independent of the network executable. |
| 6 | HTML for all locales, CSS, SVG and JavaScript | 256 KiB | Reuse markup across translations. |
| 7 | Wasm-GC, then WebP in a separate class | 256 KiB each | Fetch only on demand. Keep non-ARM data out of the ARM64 filter. |

Store a group raw if compression would expand it. Record the complete path-to-class map, limits, tool versions, settings and epoch. Identical inputs must produce identical bytes. The limits are tunable packer choices. Keep the group descriptor independent of service names and startup policy.

### Cutting an ELF into groups

The writer splits **file offsets** within a regular file using the existing v0 descriptors. Every group decodes independently. Keep the ELF byte-for-byte identical, including gaps between segments. Only the writer inspects ELF headers. The reader resolves byte ranges without knowing the compiler, role or program layout.

1. Start with the table above. For example, a 333,400-byte network ELF gives ranges `[0, 65536)`, `[65536, 327680)` and `[327680, 333400)`. A request crossing a cut reads both groups. The 64 KiB bound applies only to the group at offset zero. Startup faults and readahead can touch several groups.
2. Gather file-page offsets for each role during cold boot, first forwarded traffic, first management access and individual restarts. Include the ELF and program headers. Map sampled instruction addresses back through the load bias and file-backed parts of `PT_LOAD` segments. Exclude anonymous zero-fill. Identify common pages and ranges first touched by one role.
3. Bind the profile to the final ELF SHA-256 and target page size. Label each page by its earliest use across roles. Cut where the label changes, then split long runs at the configured limits. Interior cuts must be strictly increasing page multiples relative to the file start. Keep the final partial page. Record the ordered offsets and compression settings. Fall back to the fixed layout for missing or stale profiles, invalid cuts or a plan that exceeds v0 limits. Reject the build if the fallback also exceeds them.
4. To move functions closer together, change the link order and collect a new trace from that build. Never permute the bytes of a linked ELF in the logical stream. Compare relinking separately from changing the group boundaries.

Use ARM64 BCJ with LZMA2 for code and try plain LZMA2 for data. Compare against uniform 64, 128 and 256 KiB groups and a whole-file group when it fits. Include the cost of extra descriptors, stream headers and padding. A profile changes packing only. The [image contract](#image-contract) and [worked image](#worked-image) remain unchanged.

### Host comparison

The original host experiment used **separate** `/network` and `/router` executables from the [wired userspace at `db699ba`](https://github.com/openlepus/openlepus/tree/db699ba) with the pinned LLVM toolchain. These results provide a historical baseline. Repeat the comparison with identical multi-call binaries on each filesystem.

The wired set contains 59 entries including the root, with 15,168,585 bytes of regular files. The subset keeps `/init`, `/network`, `/router` and `/www`, with 18 entries and 3,105,143 regular-file bytes. It cannot run a complete router by itself. Both exclude `/dev/console` and the device identity. Owners and timestamps are zero.

| Image, including index and 4 KiB padding | Wired (KiB) | Subset (KiB) |
| --- | ---: | ---: |
| SquashFS 4.7.5, XZ and ARM64 BCJ, 1 MiB, always use fragments | 4,988 | 884 |
| EROFS 1.9.4, LZMA level 6, 1 MiB dictionary, cluster and extent limits, fragments | 5,356 | 964 |
| v0, three programs concatenated and cut every 1 MiB | 4,972 | 852 |
| v0, independent `/init` and both service ELFs in one group | 4,852 | 736 |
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

### Image backing

Use one v0 image and one reader. The Linux adapter supplies a bounded, read-only byte range and an exact read operation. Check the offset and length against the supplied extent before I/O and against `image_bytes` once known. A short read is an error. MoonBit validation, group lookup, XZ decoding and the Linux page cache work identically for both sources. The boot configuration selects the backing for the lifetime of the mount. No mode flag goes into the image.

| Backing | Before starting the services | On a file-page miss | Retained until unmount |
| --- | --- | --- | --- |
| Block device | Validate the index and padding. Prefetch a bounded set of startup ranges in disk order. | Fetch missing stored bytes from the device and decode the required groups. | A reference to the read-only extent. Cached input can be reclaimed. |
| Compressed image in RAM | Bound the header, then read the complete image sequentially into owned pages. Validate the index and padding from that copy. | Decode from memory, including after decoded pages are evicted. | One immutable copy of the compressed image, including its index and padding. |

For the first block trial, look up the groups covering the start of `/init` and `/sbin/lepus-net` in that order. Set an initial 256 KiB budget for additional device reads including block rounding. Skip individual ranges that do not fit, then merge adjacent or overlapping ranges and issue asynchronous reads in ascending offset order. Demand reads take priority and still check every group they use. Do not decode speculatively. Compare against the same block path with explicit prefetch disabled.

For the RAM trial, reuse the initial header bytes and read the remainder once. Enforce the image limit and a board-specific RAM budget before allocation. Hold the pages across the root switch. Keep the test disk attached for the lifetime of the superblock. After preload, even a cold file must require zero further image-device reads. Settings and user data still use their own storage. Fail the mount on insufficient memory, truncation or failed verification. Never silently switch modes.

### Mount and file operations

In ARM64 QEMU, start both modes with the same bootstrap and a private read-only virtio disk at image offset zero. Preserve the router's `/dev/vda` and identify the test disk by its assigned identity. Use [Linux 6.18 VFS](https://docs.kernel.org/6.18/filesystems/vfs.html) with `get_tree_bdev` and a read-only superblock for this trial. Reject writable remounts and conflicting modes on a [reused superblock](https://github.com/torvalds/linux/blob/v6.18/fs/super.c). Use a fresh guest for each cold trial.

1. **Mount.** Validate the capped metadata, CRC, tables, ordering, strings, IDs, interval coverage and metadata padding before publishing the root. If the payload ends inside a 4 KiB block, check the zero tail and count the final block read in device mode. Reject malformed metadata with `EINVAL`, unsupported features with `EOPNOTSUPP`, failed I/O with `EIO` and failed allocations with `ENOMEM`. Release partial state on every failure. Defer group decoding to first use.
2. **Lookup.** Use the validated index for `lookup` and `iterate_shared`. Reuse one inode per entry with the normal inode cache. Resolve links through the VFS. Missing names return `ENOENT`. Expose no create, unlink, truncate or write path. Reads from a mounted system cannot mutate it. An interrupted read leaves the image unchanged.
3. **Read.** Give regular files `generic_file_read_iter`, `generic_file_readonly_mmap_prepare` and a `read_folio` implementation. Map the requested file range to logical bytes, binary-search the containing group, validate and copy each overlap. Stored groups need no sector alignment. The block adapter rounds reads to enclosing blocks within the image. Both adapters pass only the indicated slice to the decoder. Clip to EOF before copying. Zero the rest of the folio before marking it up to date. A bad checksum, length or stream fails the read with `EIO` and leaves the folio invalid. Finish and unlock it exactly once on every path, following the [locking rules](https://docs.kernel.org/6.18/filesystems/locking.html).
4. **Execute.** Use the same inode and page-cache mapping for every role executing a service ELF. A hit on a resident, up-to-date page needs no new decode. Allow executable mappings and private copy-on-write data segments. Reject shared writable mappings. Expose only the requested file bytes and zeroed EOF tail. Keep support for the musl interpreter and shared libraries.
5. **Unmount.** Stop prefetch and drain outstanding reads. Release workspace, index, device references and any owned image pages after the last reader. No on-disk flush or replay is required. Writable state has its own durability rules.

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

The [wired init profile](../apps/init/main.mbt) rejects slot, boot medium and trial variables. Compare the current wired profile with the [multi-call profile](#executables-and-roles) in isolated direct Linux boots. Installed firmware currently uses `/lab`. Moving the wired profile to slots would require an explicit change to its boot contract.

1. Select the backing before mounting. In the isolated guest, supply a test kernel, bootstrap and independent read-only image. For an installed system, the firmware would first select a slot under the existing one-shot trial rules.
2. The bootstrap mounts the image under a temporary root, prepares writable mounts and identity, switches root and execs `/init` as PID 1. Keep temporary kernel mounts on the old root. Leave final `/dev`, `/proc` and `/sys` mounts to the existing init program. Preserve any trial state and deadline through this handoff.
3. PID 1 brings up loopback and starts the network owner and manager independently. Fetch their code through page faults. Keep the existing [startup dependencies](architecture.md#router-startup). Port detection can overlap settings recovery. Once packet policy and LAN are ready, the network owner can start the DHCP and DNS roles and the HTTPS service. Forwarding also needs a default route.
4. After wired readiness, allow radio discovery, gateway checks and user-data mounting. Decode dashboard assets on request. Keep blanket decompression and browser startup off the forwarding path.

### Firmware boundary

A possible later slot layout is a versioned descriptor followed by the kernel, bootstrap and one contiguous LepusFS extent, each starting on a 4 KiB boundary relative to the slot. The descriptor must bind each offset, length and digest to the intended slot payload. Reject overflow, overlap and out-of-slot ranges. Keep the image identical for A and B. Give Linux a read-only view bounded to the selected extent. The 64 MiB parser limit never overrides a smaller slot budget.

If firmware already reads the whole image to verify it, the block path may read some bytes twice. A later RAM handoff could reuse those verified bytes. It needs a separate reserved range, exact length, image identity and explicit ownership transfer through final release. Linux normally [frees the external initrd after unpacking](https://github.com/torvalds/linux/blob/v6.18/init/initramfs.c). Both [U-Boot](../platform/uboot/ab.env) and [EFI](../platform/efi/loader/platform.c) append device identity to that archive. Keep the bootstrap and identity outside the retained image. Count any extra copy and its lifetime. Test firmware reuse separately from the initial Linux preload.

This would require coordinated changes to both loaders, signed update packaging, device installation, readback and Web Rescue. Preserve full payload verification before execution and count verification I/O even when subsequent decoding is lazy. CRC32 only detects accidental damage. Do not reinterpret existing `OLST` or `OLUP` media. Reject unsupported layouts before writing. Test either slot as the confirmed version, an interrupted inactive-slot update, a bad image and a failed trial. Require explicit confirmation within the 90-second system trial. If bootstrap fails after a trial request was consumed, reboot to the confirmed slot. Failure on the confirmed slot must trigger a recovery request or halt for recovery. Blind retries can loop. Keep Web Rescue independent of LepusFS.

## Comparing boot time and memory

Run three cases on the **same image SHA-256**. Use block reads without explicit prefetch as the control, block reads with startup prefetch, and a sequential load of the compressed image into RAM. The first comparison isolates the value of prefetch. The second asks whether retaining the image saves enough time to justify its memory cost. No timing or RAM result is available for these paths yet.

Keep the kernel, bootstrap, verification policy, roles, configured RAM, CPU count, storage and traffic identical within each comparison. Use disposable media and alternate the run order. Document guest and host cache conditions. Avoid an extra untimed checksum pass that warms one case. Report direct Linux, U-Boot and EFI separately. QEMU can verify correctness and I/O patterns. Repeat on the same board, controller and SD card before choosing a hardware default.

### Measurements per run

| Question | Evidence to record |
| --- | --- |
| When can a client use the router? | Use the [first forwarded round trip](testing.md#first-forwarded-round-trip) in milliseconds from QEMU launch or the reboot request. Include all loading and verification. Mark bootstrap entry, preload completion when applicable, mount, final `/init` readiness, DHCP/DNS and HTTPS separately. |
| How much RAM is needed? | Record configured RAM, firmware reservations, overlapping copies at handoff, retained image bytes and peak mount allocations. Use a dedicated sampler to record [used memory](../apps/dashboard/history.mbt) as `MemTotal − MemAvailable` in bytes every 100 ms from the bootstrap through 60 seconds after `routing`. Report the sampled peak, minimum available memory and median use over the final 30 seconds under fixed load. |
| What explains the difference? | Break out metadata, decoder workspace, cached compressed input, decoded pages, page tables and summed service [PSS](https://man7.org/linux/man-pages/man5/proc_pid_smaps.5.html). These counters overlap. Do not add them to system usage. Track temporary allocations before sampling starts and any reserved memory excluded from `MemTotal`. |
| What did the medium serve? | Count image read requests, offsets and bytes by phase, including verification, preload, unused prefetch and rereads. Track requested file bytes, bytes decoded, faults and cache hits separately. Exclude settings and user-data traffic from image counts. |

Adapt the [lab launcher](../tests/e2e/router-lab.mjs) and [forwarding test](../tests/e2e/forwarding.test.mjs) for wired forwarding and a supported reboot trigger first. The current wired profile excludes the forwarding fixture and ignores lab serial commands. Keep the existing 50 ms probe and host monotonic clock. Finish the memory window before rebooting. Measure dashboard readiness in separate matched browser runs.

Test one and two vCPUs with at least 20 cold starts and 20 whole-system reboots per configuration. Compute intervals within each run before reporting nearest-rank p50 and p95. Report warm role restarts, failures and missing observations separately.

## Acceptance tests

- **Host.** Check the worked image and exact SHA-256, repeated builds, an empty tree, maximum field values, out-of-range references, name collisions, directory cycles, truncated and corrupt groups and unsupported features. Recompute metadata CRC in structural negative tests so they reach the intended check. Compare extracted ELF digests across fixed, profiled and fallback builds. Exercise cuts inside a segment, reads across cuts and stale profiles.
- **Kernel.** Use [KUnit](https://docs.kernel.org/6.18/dev-tools/kunit/index.html) for adapter boundaries and error cleanup. In ARM64 QEMU compare lookup, directory continuation, `stat`, `readlink`, `pread`, EOF, executable mappings and concurrent faults against the source tree. Repeat after unmount and remount under memory pressure. Inject device errors. Verify a failed read never publishes bytes from another file.
- **Backing.** Run the same correctness suite on both sources. Bound physical prefetch bytes and test a failed speculative read followed by demand access. After RAM preload, evict decoded pages and read a cold file with zero further image-device reads. Test allocation failure, short input, corrupt data, conflicting mounts and cleanup after failed mounts and unmounts.
- **Page sharing.** Run two roles from the same device and inode with separate PIDs. Keep a common page resident in the first role. Displace the decoder buffer with another group. When the second role first touches that page, verify there is no new `read_folio` or decode for its offset. Exercise private writes, eviction and concurrent faults. Check a symlinked library and two processes loading the same `.so`.
- **Isolation.** Reject invalid roles. Kill or stall DNS and check that the lease worker still responds. Restart the manager during a network trial and verify forwarding, deadlines and rollback. Separately corrupt a common group on cold media and check failure for every reader that needs it.
- **Comparison.** First vary executable layout on one filesystem with the same services and process boundaries. Then freeze each manifest and ELF digest across LepusFS, SquashFS and EROFS. Rebuild the same content as a gzip level 1 initramfs for an end-to-end baseline. The [normal wired build](../tools/lab.sh) uses uncompressed cpio and the [firmware package](../tools/virt-update.sh) has a larger lab manifest. Report changes in ELF bytes, compressed payload, padded image and total package separately.
- **Decision.** Compare [boot time and memory](#comparing-boot-time-and-memory) within each board budget. Disqualify a mode if it breaks recovery, exceeds peak RAM or leaves insufficient steady-state headroom. Compare p95 time to `forwarded` among viable modes. Prefer lower retained memory if timing differences are within measurement noise. A default switch still requires equivalent behavior and no forwarding regression. Including the kernel delta, the complete package must be smaller than the best suitable baseline.
