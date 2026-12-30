// Freestanding access to staged bytes and the fixed virt provisioning regions.
#include <stdint.h>
#include <string.h>
#ifndef OPENLEPUS_RESCUE_COMPACT
#include "seed.h"
#endif
extern unsigned char *media_read(unsigned, unsigned);
extern int media_writable(void);
extern int media_write(unsigned, unsigned, const unsigned char *);
#include <mbedtls/sha256.h>

enum { A = 100352, B = 198656, END = 296960, CHUNK = 256 };
static const unsigned char *bundle;
static int length, mode, scanning;
#ifndef OPENLEPUS_RESCUE_COMPACT
static unsigned char receipt[512] = "OLRC-install";
static const unsigned char marker[512] = "OLRCvirt-a64";
static const unsigned char a[512] = "AOK!", b[512] = "BOK!";
#endif

int stage_bind(const unsigned char *data, int size) {
  mode = scanning = 0;
  bundle = data;
  length = data && size > 0 ? size : 0;
  return length;
}
int stage_copy(int offset, unsigned char *out, int size) {
  if (offset < 0 || size < 0 || offset > length - size)
    return -1;
  memcpy(out, bundle + offset, size);
  return 0;
}
int stage_hash(int offset, int size, unsigned char *out) {
  if (offset < 0 || size < 0 || offset > length - size)
    return -1;
  return mbedtls_sha256(bundle + offset, size, out, 0);
}

#ifdef OPENLEPUS_RESCUE_COMPACT
int compact_write(unsigned lba, unsigned pos, unsigned count, int commit, int replace) {
  if (!count || count > CHUNK || pos > CHUNK - count ||
      (pos + count) * 512 > length ||
      !((lba >= 131072 && lba <= 163840 - count) ||
        (lba >= 229376 && lba <= 262144 - count) ||
        (replace && lba >= 262144 && lba <= 294912 - count) ||
        (replace && lba >= 294912 && lba <= 327680 - count))) return -1;
  const unsigned char *data = bundle + pos * 512;
  if (commit) return media_write(lba, count, data);
  const unsigned char *old = media_read(lba, count);
  if (!old) return -1;
  if (!memcmp(old, data, count * 512)) return 0;
  if (replace) return 1;
  for (unsigned i = 0; i < count * 512; i++)
    if (old[i] && old[i] != data[i]) return -1;
  return 1;
}
#else
// MoonBit chooses contiguous source ranges. Keep the scan interlock at
// the physical write boundary and never return borrowed EFI pointers.
static unsigned scan_pos, scan_next, scan_prefix, pending_count;
enum source { ZERO, MBR, MARKER, RECEIPT, DEVICE, FILESYSTEM, IMAGE, SIGNED_BLOCK };

int media_scan_block(unsigned pos, unsigned count, unsigned source, unsigned offset, unsigned char *digest) {
  if (!scanning || pos != scan_pos || !count || count > CHUNK || pos > END - count)
    return -1;
  scanning = 0;
  pending_count = 0;
  const unsigned char *data = NULL;
  unsigned bytes = count * 512;
  switch (source) {
  case ZERO: case FILESYSTEM: break;
  case MBR: case MARKER: case RECEIPT:
    if (count != 1) return -1;
    data = source == MBR ? mbr : source == MARKER ? marker : receipt;
    break;
  case DEVICE:
    if (bytes > sizeof(device) || offset > sizeof(device) - bytes) return -1;
    data = device + offset;
    break;
  case IMAGE:
    if (scan_prefix || bytes > length || offset > length - bytes) return -1;
    data = bundle + offset;
    break;
  case SIGNED_BLOCK:
    if (scan_prefix < 32 || offset > scan_prefix - 32) return -1;
    break;
  default: return -1;
  }
  const unsigned char *p = media_read(pos, count);
  if (!p) return -1;
  if (source == SIGNED_BLOCK) {
    unsigned i = 0;
    while (i < bytes / 8 && !((const uint64_t *)p)[i]) ++i;
    if (i != bytes / 8) {
      if (mbedtls_sha256(p, bytes, digest, 0)) return -1;
      pending_count = count;
      return 1;
    }
  } else {
    for (unsigned j = 0; j < count; ++j, p += 512) {
      unsigned i = 0;
      while (i < 64 && !((const uint64_t *)p)[i]) ++i;
      if (i == 64) continue;
      const unsigned char *want = data ? data + j * 512 : NULL;
      if (source == FILESYSTEM) {
        unsigned total = sizeof(filesystems) / sizeof(filesystems[0]);
        while (scan_next < total && filesystems[scan_next].lba < pos + j)
          ++scan_next;
        if (scan_next < total && filesystems[scan_next].lba == pos + j)
          want = filesystems[scan_next].data;
      }
      if (!want || memcmp(p, want, 512)) return -1;
    }
  }
  pending_count = count;
  return 0;
}

// Only advance after MoonBit accepts the block, including its signed digest.
void scan_accept(void) {
  if (!pending_count) return;
  scan_pos += pending_count;
  pending_count = 0;
  scanning = scan_pos < END;
  if (!scanning) mode = 1;
}

#ifdef OPENLEPUS_RECOVERY
// Independently bound physical writes to the prepared slot.
static unsigned slot, payload_bytes;
#endif

int bind_target(unsigned target, unsigned prefix, unsigned payload) {
  mode = scanning = 0;
  if (!media_writable() || !length || prefix > length) return -1;
#ifdef OPENLEPUS_RECOVERY
  if (!prefix || !payload || payload > (B - A) * 512 ||
      (target != A && target != B)) return -1;
  slot = target;
  payload_bytes = payload;
#else
  if (prefix || payload || target || (length - 256) % 512) return -1;
#endif
  scan_prefix = prefix;
  return 0;
}

int match_device(void) {
  const unsigned char *identity = media_read(128, 128);
  if (!identity || memcmp(identity, device, sizeof(device))) return -1;
  mode = 2;
  return 0;
}

int match_receipt(void) {
#ifdef OPENLEPUS_RECOVERY
  if (slot != A) return -1;
#endif
  if (stage_hash(256, (scan_prefix ? scan_prefix : length) - 256, receipt + 16) ||
      mbedtls_sha256(device, sizeof(device), receipt + 48, 0))
    return -1;
  const unsigned char *journal = media_read(11, 1);
  if (!journal) return -1;
  scan_pos = scan_next = pending_count = 0;
  scanning = 1;
  return !memcmp(journal, receipt, 512);
}

#ifdef OPENLEPUS_RECOVERY
int stream_store(unsigned sector, unsigned size) {
  if (!mode || !size || size % 512 || size > length || sector < slot ||
      size > payload_bytes || sector - slot > (payload_bytes - size) / 512)
    return -1;
  return media_write(sector, size / 512, bundle);
}

#endif
#endif

#ifdef OPENLEPUS_RECOVERY
// Re-read the two boot components before publishing any boot record.
// Only the existing EFI block buffer and a SHA context are needed.
static mbedtls_sha256_context ctx;
int stream_check(void) {
  mbedtls_sha256_init(&ctx);
  return mbedtls_sha256_starts(&ctx, 0);
}

int stream_readback(unsigned first, unsigned n) {
  if (!n || n > CHUNK * 512) return -1;
  const unsigned char *data = media_read(first, (n + 511) / 512);
  return data ? mbedtls_sha256_update(&ctx, data, n) : -1;
}

int stream_digest(unsigned char *digest) {
  return mbedtls_sha256_finish(&ctx, digest);
}

void stream_free(void) { mbedtls_sha256_free(&ctx); }
#endif

#ifndef OPENLEPUS_RESCUE_COMPACT
int store_image(unsigned lba, unsigned offset, unsigned size) {
#ifdef OPENLEPUS_RECOVERY
  return -1;
#else
  if (!mode || (lba != A && !(mode == 2 && lba == B)) ||
      !size || size > CHUNK * 512 || offset % 512 || size % 512 ||
      length < 256 || length - 256 > (B - A) * 512 ||
      size > length - 256 || offset > length - 256 - size) return -1;
#ifdef OPENLEPUS_MEDIA_TEST
  extern int fixture_interrupt(void);
  if (fixture_interrupt() == 4) return -1;
#endif
  if (media_write(lba + offset / 512, size / 512, bundle + 256 + offset))
    return -1;
#ifdef OPENLEPUS_MEDIA_TEST
  if (fixture_interrupt() == 40) return -1;
#endif
  return 0;
#endif
}

int media_store(int part, int lba, int size) {
  if (!mode) return -1;
#ifdef OPENLEPUS_MEDIA_TEST
  extern int fixture_interrupt(void);
  if (fixture_interrupt() == part) return -1;
#endif
#ifdef OPENLEPUS_RECOVERY
  if (part == 4) return -1;
  if (mode == 2 && part != (slot == A ? 7 : 8)) return -1;
#endif
  if (mode == 2) {
    if (lba != 9 || size != 512 || (part != 7 && part != 8)) return -1;
    return media_write(9, 1, part == 7 ? a : b);
  }
  if (part == 2 && lba == 128 && size == sizeof(device))
    return media_write(128, 128, device);
  if (part == 3 && lba == 2048 && size == 48 * 1024 * 1024) {
    for (unsigned i = 0; i < sizeof(filesystems) / sizeof(filesystems[0]); ++i) {
      unsigned pos = filesystems[i].lba;
      if (pos < 2048 || pos >= A || media_write(pos, 1, filesystems[i].data))
        return -1;
    }
    return 0;
  }
  if (size != 512) return -1;
  if (part == 1 && lba == 11) return media_write(11, 1, receipt);
  if (part == 5 && lba == 10) return media_write(10, 1, marker);
  if (part == 6 && lba == 0) return media_write(0, 1, mbr);
  if (part == 7 && lba == 8) return media_write(8, 1, a);
  return -1;
}
#endif
