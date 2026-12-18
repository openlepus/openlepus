# LepusFS v0

LepusFS is an experimental read-only Linux filesystem. The [ARM64 boot example](testing.md#lepusfs-disk-and-root-boot) runs one [static program](../tests/lepusfs/main.mbt) as PID 1 from a virtio disk. It reads `/message` and powers off. Router images continue to use an initramfs.

## Fixed-block baseline

The [writer](../tools/lepusfs.mbtx) packs a directory of regular files, directories and symbolic links. It preserves UTF-8 names, permission bits and symlink targets. UID, GID and timestamps are zero. It rejects hard links, sparse files, set-ID bits, special files and extended attributes. Linux supplies device nodes through devtmpfs.

The writer sorts regular files by unsigned path bytes. Each nonempty file starts a new group. Groups contain up to 128 KiB of decoded data. The writer uses one XZ stream per group with LZMA2 preset 6, a 128 KiB dictionary and CRC32. It stores the raw bytes when compression saves no space.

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
- Sort non-root entries strictly by parent index and then name, comparing unsigned bytes with the shorter prefix first. Names contain 1 to 255 bytes. Reject NUL, slash, `.`, `..` and duplicate siblings. Look up names by binary search on the pair of parent index and name. Iterate in table order with synthetic `.` and `..`.
- The string area contains each entry's name followed immediately by its symlink target, if any, in entry order without terminators or gaps. Both offsets into strings are relative to the start of this area. Consume it exactly.
- `mode` contains the Linux file type and permission bits including sticky directories. Reject set-ID bits, unsupported types, unmappable IDs and nonzero reserved fields. Directory size and start are zero. Regular-file start is a logical byte offset. Empty files have start zero. For a symlink, start is the target offset in strings and size is 1 to 4095 bytes. Preserve absolute and relative targets verbatim, reject NUL and leave traversal to the VFS.
- Nonempty regular-file ranges must cover `[0, logical_bytes)` exactly once. A file may span groups. Distinct paths have distinct inodes.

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

The v0 reader accepts one LZMA2 block per XZ stream, optionally with an ARM64 BCJ filter. The dictionary limit is 4 MiB. Each stream must consume the exact stored length and yield the exact decoded length. Reject unknown versions, flags and codecs.

## Kernel reader

At mount, the [MoonBit reader](../platform/linux/lepusfs/disk.mbt) bounds the header and validates the index. The [Linux adapter](../platform/linux/lepusfs/disk.c) checks the metadata CRC, final padding and user and group IDs. A failed check stops the mount.

On a page fault, the reader maps the file offset to a group and an offset within it. The adapter reads the group from the block device, verifies its raw checksum or decodes it through Linux XZ, and copies the requested bytes into the page cache. It zeroes the page beyond EOF. A failed read or decode returns an I/O error.

Each mount keeps immutable metadata and caches one decoded group. A mutex protects the shared decoder and group buffer. The reader borrows buffers through [three memory accessors](../platform/linux/lepusfs/disk.h) for the duration of a call. Only the mount-time scratch buffer is writable from MoonBit.
