// SPDX-License-Identifier: GPL-2.0-only

///|
/// Borrowed for one call. The adapter retains the validated metadata
/// unchanged until unmount. Only the mount-time scratch span is writable.
#external
pub type Span

///|
extern "C" fn byte_at(base : Span, offset : UInt32) -> UInt32 = "lepusfs_load8"

///|
/// All offsets count bytes. The 32-bit helpers use little-endian words.
extern "C" fn word(base : Span, offset : UInt32) -> UInt32 = "lepusfs_load32"

///|
extern "C" fn set_word(base : Span, offset : UInt32, value : UInt32) -> Unit = "lepusfs_store32"

///|
const Invalid : Int32 = -22 // EINVAL

///|
const Unsupported : Int32 = -95 // EOPNOTSUPP

///|
fn entry(index : UInt32) -> UInt32 {
  64 + 32 * index
}

///|
fn groups(meta : Span) -> UInt32 {
  entry(word(meta, 20))
}

///|
fn strings(meta : Span) -> UInt32 {
  groups(meta) + 24 * word(meta, 24)
}

///|
fn zeroes(meta : Span, start : UInt32, end : UInt32) -> Bool {
  for i in start..<end {
    guard byte_at(meta, i) == 0 else { return false }
  }
  true
}

///|
/// The adapter supplies at least the first 64 bytes. Cap every count
/// before using it in table arithmetic. Return the padded metadata length.
pub fn lepusfs_header(meta : Span, device_bytes : UInt64) -> Int32 {
  guard device_bytes >= 64 &&
    word(meta, 0) == 0x5550454c &&
    word(meta, 4) == 0x00534653 else {
    return Invalid
  }
  let version_and_size = word(meta, 8)
  guard (version_and_size & 0xffff) == 0 && word(meta, 12) == 0 else {
    return Unsupported
  }
  let image = word(meta, 16)
  let count = word(meta, 20)
  guard version_and_size >> 16 == 64 &&
    image <= 64 * 1024 * 1024 &&
    image.to_uint64() <= device_bytes &&
    (image & 4095) == 0 &&
    count >= 1 &&
    count <= 4096 &&
    word(meta, 24) <= 4096 &&
    word(meta, 32) <= 256 * 1024 * 1024 &&
    zeroes(meta, 44, 64) else {
    return Invalid
  }
  let end = strings(meta).to_uint64() + word(meta, 28).to_uint64()
  let padded = (end + 4095) >> 12 << 12
  guard padded <= 1024 * 1024 && padded <= image.to_uint64() else {
    return Invalid
  }
  padded.to_int()
}

///|
/// Validate table order and perform lookups with the same comparison.
/// Within a parent, compare unsigned name bytes with a shorter prefix first.
fn compare_entry(
  meta : Span,
  base : UInt32,
  e : UInt32,
  parent : UInt32,
  name : Span,
  offset : UInt32,
  size : UInt32,
) -> Int32 {
  let owner = word(meta, e)
  if owner != parent {
    return if owner < parent { -1 } else { 1 }
  }
  let left = base + word(meta, e + 4)
  let len = word(meta, e + 8) & 0xffff
  for i in 0U..<len {
    if i == size {
      return 1
    }
    let x = byte_at(meta, left + i)
    let y = byte_at(name, offset + i)
    if x != y {
      return if x < y { -1 } else { 1 }
    }
  }
  if len < size {
    -1
  } else {
    0
  }
}

///|
fn valid_name(meta : Span, offset : UInt32, size : UInt32) -> Bool {
  guard size > 0 && size <= 255 else { return false }
  let dot = b'.'.to_uint()
  if byte_at(meta, offset) == dot &&
    (size == 1 || (size == 2 && byte_at(meta, offset + 1) == dot)) {
    return false
  }
  for i in 0U..<size {
    let b = byte_at(meta, offset + i)
    guard b != 0 && b != b'/'.to_uint() else { return false }
  }
  true
}

///|
/// Parents already passed validation, so every hop decreases the index.
fn valid_parent(meta : Span, index : UInt32, parent : UInt32) -> Bool {
  guard parent < index && word(meta, entry(parent) + 8) >> 28 == 4 else {
    return false
  }
  let mut ancestor = parent
  for _ in 0..<64 {
    if ancestor == 0 {
      return true
    }
    ancestor = word(meta, entry(ancestor))
  }
  false
}

///|
/// Scratch contains one entry offset for each nonempty regular file.
/// Maintain a min-heap by logical start without recursion or allocation.
fn sift_down(meta : Span, heap : Span, root : UInt32, count : UInt32) -> Unit {
  let item = word(heap, 4 * root)
  let start = word(meta, item + 24)
  let mut pos = root
  while pos < count / 2 {
    let mut child = 2U * pos + 1
    let mut next = word(heap, 4 * child)
    if child + 1 < count {
      let right = word(heap, 4 * (child + 1))
      if word(meta, right + 24) < word(meta, next + 24) {
        next = right
        child += 1
      }
    }
    if start <= word(meta, next + 24) {
      break
    }
    set_word(heap, 4 * pos, next)
    pos = child
  }
  set_word(heap, 4 * pos, item)
}

///|
fn exact_coverage(meta : Span, heap : Span, count : UInt32) -> Bool {
  let mut pos = count / 2
  while pos != 0 {
    pos -= 1
    sift_down(meta, heap, pos, count)
  }
  let mut remaining = count
  let mut cursor = 0U
  while remaining != 0 {
    let e = word(heap, 0)
    guard word(meta, e + 24) == cursor else { return false }
    // Both endpoints were bounded by logical_bytes in the namespace pass.
    cursor += word(meta, e + 20)
    remaining -= 1
    if remaining > 0 {
      set_word(heap, 0, word(heap, 4 * remaining))
      sift_down(meta, heap, 0, remaining)
    }
  }
  cursor == word(meta, 32)
}

///|
fn valid_entries(meta : Span, scratch : Span) -> Bool {
  let base = strings(meta)
  let length = word(meta, 28)
  let total = word(meta, 32)
  let mut used = 0U
  let mut files = 0U
  for i in 0U..<word(meta, 20) {
    let e = entry(i)
    let parent = word(meta, e)
    let mode_and_length = word(meta, e + 8)
    let name_len = mode_and_length & 0xffff
    let mode = mode_and_length >> 16
    let kind = mode & 0xf000
    let size = word(meta, e + 20)
    let start = word(meta, e + 24)
    guard word(meta, e + 4) == used &&
      name_len <= length - used &&
      (mode & 0xc00) == 0 &&
      word(meta, e + 12) != 0xffffffff &&
      word(meta, e + 16) != 0xffffffff &&
      word(meta, e + 28) == 0 else {
      return false
    }
    if i == 0 {
      guard parent == 0 && name_len == 0 && kind == 0x4000 else { return false }
    } else {
      let name = base + used
      guard valid_parent(meta, i, parent) && valid_name(meta, name, name_len) else {
        return false
      }
      let order = compare_entry(
        meta,
        base,
        e - 32,
        parent,
        meta,
        name,
        name_len,
      )
      guard order < 0 else { return false }
    }
    used += name_len
    match kind {
      0x4000 => {
        guard size == 0 && start == 0 else { return false }
      }
      0x8000 =>
        if size == 0 {
          guard start == 0 else { return false }
        } else {
          guard start <= total && size <= total - start else { return false }
          set_word(scratch, 4 * files, e)
          files += 1
        }
      0xa000 => {
        guard start == used && size > 0 && size <= 4095 && size <= length - used else {
          return false
        }
        for j in 0U..<size {
          guard byte_at(meta, base + used + j) != 0 else { return false }
        }
        used += size
      }
      _ => return false
    }
  }
  used == length && exact_coverage(meta, scratch, files)
}

///|
/// Supply the complete metadata from the same header and N words of
/// scratch. The adapter verifies CRC and final padding. Return the largest
/// decoded group size for the per-mount output buffer, or a negative errno.
pub fn lepusfs_validate(
  meta : Span,
  data_start : UInt32,
  scratch : Span,
) -> Int32 {
  guard data_start >= 64 &&
    data_start <= 1024 * 1024 &&
    lepusfs_header(meta, 64 * 1024 * 1024) == data_start.reinterpret_as_int() &&
    zeroes(meta, strings(meta) + word(meta, 28), data_start) &&
    valid_entries(meta, scratch) else {
    return Invalid
  }
  let image = word(meta, 16)
  let total = word(meta, 32)
  let mut physical = data_start
  let mut logical = 0U
  let mut largest = 0U
  let base = groups(meta)
  for i in 0U..<word(meta, 24) {
    let g = base + 24 * i
    let decoded = word(meta, g + 8)
    let stored = word(meta, g + 12)
    guard word(meta, g) == logical &&
      word(meta, g + 4) == physical &&
      stored > 0 &&
      stored <= decoded &&
      decoded <= 4 * 1024 * 1024 &&
      decoded <= total - logical &&
      stored <= image - physical else {
      return Invalid
    }
    match word(meta, g + 16) {
      0 => {
        guard stored == decoded else { return Invalid }
      }
      1 => {
        guard word(meta, g + 20) == 0 else { return Invalid }
      }
      _ => return Unsupported
    }
    logical += decoded
    physical += stored
    if decoded > largest {
      largest = decoded
    }
  }
  guard logical == total && image - physical < 4096 else { return Invalid }
  largest.reinterpret_as_int()
}

///|
/// Search the validated (parent, name) index. The borrowed name spans len bytes.
pub fn lepusfs_lookup(
  meta : Span,
  parent : UInt32,
  name : Span,
  len : UInt32,
) -> Int32 {
  let base = strings(meta)
  let mut low = 1U
  let mut high = word(meta, 20)
  while low < high {
    let mid = low + (high - low) / 2
    let cmp = compare_entry(meta, base, entry(mid), parent, name, 0, len)
    if cmp == 0 {
      return mid.reinterpret_as_int()
    }
    if cmp < 0 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  -2 // ENOENT
}

///|
/// Map a regular file byte to (group index << 32) | decoded offset.
/// Keep a 64-bit file offset through the EOF check. Return -1 on a miss.
pub fn lepusfs_range(meta : Span, index : UInt32, offset : UInt64) -> Int64 {
  guard index < word(meta, 20) else { return -1 }
  let e = entry(index)
  guard word(meta, e + 8) >> 28 == 8 && offset < word(meta, e + 20).to_uint64() else {
    return -1
  }
  let logical = word(meta, e + 24) + offset.to_uint()
  let mut low = 0U
  let mut high = word(meta, 24)
  let base = groups(meta)
  while low < high {
    let mid = low + (high - low) / 2
    let g = base + 24 * mid
    let group_start = word(meta, g)
    let decoded = word(meta, g + 8)
    if logical < group_start {
      high = mid
    } else if logical - group_start >= decoded {
      low = mid + 1
    } else {
      let skip = logical - group_start
      return (mid.to_int64() << 32) | skip.to_int64()
    }
  }
  -1
}

///|
/// The Linux decoder handles XZ syntax and checksums. The v0 profile
/// additionally requires CRC32 and permits only ARM64 BCJ before LZMA2.
pub fn lepusfs_xz_header(data : Span, len : UInt32) -> Int32 {
  guard len >= 14 && byte_at(data, 7) == 1 else { return Invalid }
  let flags = byte_at(data, 13)
  if (flags & 1) == 0 {
    return 0
  }
  // Skip the optional compressed and uncompressed size fields.
  let mut off = 14U
  for bit in 6..<8 {
    if ((flags >> bit) & 1) != 0 {
      for ;; {
        guard off < len else { return Invalid }
        let b = byte_at(data, off)
        off += 1
        if b < 0x80 {
          break
        }
      }
    }
  }
  guard off < len && byte_at(data, off) == 10 else { return Invalid }
  0
}

///|
/// In the final decoder window, the footer gives the index size in words
/// minus one. The record count follows the one-byte index indicator.
pub fn lepusfs_xz_one_block(data : Span, len : UInt32) -> Int32 {
  guard len >= 12 else { return Invalid }
  let bytes = (word(data, len - 8).to_uint64() + 1) * 4
  guard bytes <= (len - 12).to_uint64() &&
    byte_at(data, len - 12 - bytes.to_uint() + 1) == 1 else {
    return Invalid
  }
  0
}
