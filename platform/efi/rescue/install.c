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
  length = data && size >= 1792 && size <= 48 * 1024 * 1024 ? size : 0;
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
int compact_record(unsigned lba, const unsigned char *data) {
  if (lba != 90112 && lba != 90113) return -1;
  return media_write(lba, 1, data);
}

int compact_write(unsigned lba, unsigned pos, unsigned count) {
  if (!count || count > CHUNK || pos > CHUNK - count ||
      (pos + count) * 512 > length ||
      !((lba >= 131072 && lba <= 163840 - count) ||
        (lba >= 229376 && lba <= 262144 - count))) return -1;
  const unsigned char *old = media_read(lba, count);
  const unsigned char *data = bundle + pos * 512;
  if (!old) return -1;
  if (!memcmp(old, data, count * 512)) return 0;
  for (unsigned i = 0; i < count * 512; i++)
    if (old[i] && old[i] != data[i]) return -1;
  return media_write(lba, count, data);
}
#else
// A resumed install may only contain whole sectors of this exact image
// and this board's seed. Unknown data anywhere vetoes the operation.
static const unsigned char *expected(unsigned pos, unsigned *next) {
  if (pos == 0) return mbr;
  if (pos == 10) return marker;
  if (pos == 11) return receipt;
  if (pos >= 128 && pos < 256) return device + (pos - 128) * 512;
  while (*next < sizeof(filesystems) / sizeof(filesystems[0]) && filesystems[*next].lba < pos)
    ++*next;
  if (*next < sizeof(filesystems) / sizeof(filesystems[0]) && filesystems[*next].lba == pos)
    return filesystems[*next].data;
  if (pos >= A && pos < A + (length - 256) / 512)
    return bundle + 256 + (pos - A) * 512;
  return NULL;
}

// With a signed manifest the original image is not resident. A previously
// written block must be all zero or match its exact entry in the signed table.
static int check_block(const unsigned char *p, unsigned n, const unsigned char *hash) {
  unsigned i = 0;
  while (i < n / 8 && !((const uint64_t *)p)[i]) ++i;
  if (i == n / 8) return 0;
  unsigned char got[32];
  return mbedtls_sha256(p, n, got, 0) || memcmp(got, hash, 32);
}

// One authorized installer owns this cursor. Writes stay disabled until
// every sector has been checked, even across network turns.
static unsigned scan_pos, scan_next, scan_prefix, scan_payload;
static int scan_resume;
int media_scan_block(unsigned pos, unsigned count) {
  if (!scanning || pos != scan_pos || pos >= END || count > CHUNK)
    return -1;
  scanning = 0;
  const unsigned char *p = media_read(pos, CHUNK);
  if (!p) return -1;
  if (count) {
    if (!scan_resume || !scan_prefix || pos < A ||
        pos + count > A + scan_payload / 512 ||
        check_block(p, count * 512, bundle + 768 + (pos - A) / CHUNK * 32))
      return -1;
    p += count * 512;
  }
  for (unsigned j = count; j < CHUNK; ++j, p += 512) {
    unsigned i = 0;
    while (i < 64 && !((const uint64_t *)p)[i]) ++i;
    if (i == 64) continue;
    if (scan_prefix && pos + j >= A) return -1;
    const unsigned char *data = scan_resume ? expected(pos + j, &scan_next) : NULL;
    if (!data || memcmp(p, data, 512)) return -1;
  }
  scan_pos += CHUNK;
  scanning = scan_pos < END;
  if (!scanning) mode = 1;
  return 0;
}

static int prepare_target(int action, unsigned prefix, unsigned payload) {
  mode = scanning = 0;
  if (!media_writable() || !length || (!prefix && (length - 256) % 512))
    return -1;
  if (action == 2) {
    unsigned char *identity = media_read(128, 128);
    if (!identity || memcmp(identity, device, sizeof(device)))
      return -1;
  } else if (action == 1) {
    if (stage_hash(256, (prefix ? prefix : length) - 256, receipt + 16) ||
        mbedtls_sha256(device, sizeof(device), receipt + 48, 0))
      return -1;
    const unsigned char *journal = media_read(11, 1);
    if (!journal) return -1;
    scan_resume = !memcmp(journal, receipt, 512);
    scan_pos = scan_next = 0;
    scan_prefix = prefix;
    scan_payload = payload;
    scanning = 1;
    return scan_resume ? 2 : 1;
  } else return -1;
  mode = action;
  return 0;
}

int media_prepare(int action) {
  return prepare_target(action, 0, 0);
}

#ifdef OPENLEPUS_RECOVERY
// Independently bound every physical write to the prepared slot.
static unsigned slot, payload_bytes, written;
int stream_prepare(int action, unsigned target, unsigned prefix, unsigned payload) {
  if (!payload || payload % 512 || payload > (B - A) * 512 ||
      prefix > length || prefix != 768 + ((payload + 131071) / 131072) * 32 ||
      (target != A && !(action == 2 && target == B)))
    return -1;
  slot = target;
  payload_bytes = payload;
  written = 0;
  return prepare_target(action, prefix, payload);
}


int stream_store(unsigned sector, unsigned size) {
  if (!mode || !size || size % 512 || size > length ||
      sector != slot + written / 512 || written > payload_bytes ||
      size > payload_bytes - written || media_write(sector, size / 512, bundle))
    return -1;
  written += size;
  return 0;
}

#endif
#endif

#ifdef OPENLEPUS_RECOVERY
// Re-read the two boot components before publishing any boot record.
// Only the existing EFI block buffer and a SHA context are needed.
static mbedtls_sha256_context ctx;
static unsigned check_sector, remaining;
int stream_check(unsigned sector, unsigned bytes) {
#ifdef OPENLEPUS_RESCUE_COMPACT
  if (!bytes || bytes > 16 * 1024 * 1024 ||
      (sector != 131072 && sector != 229376)) return -1;
#else
  if (!mode || written != payload_bytes || !bytes || sector > written / 512 ||
      bytes > written - sector * 512) return -1;
#endif
  mbedtls_sha256_init(&ctx);
  if (mbedtls_sha256_starts(&ctx, 0)) {
    mbedtls_sha256_free(&ctx);
    return -1;
  }
  check_sector = sector;
  remaining = bytes;
  return 1;
}

int stream_readback(const unsigned char *expected_hash) {
  if (!remaining) return -1;
  unsigned char digest[32];
  int result = -1;
  unsigned n = remaining < CHUNK * 512 ? remaining : CHUNK * 512;
  unsigned count = (n + 511) / 512;
  unsigned first = check_sector;
#ifndef OPENLEPUS_RESCUE_COMPACT
  first += slot;
#endif
  const unsigned char *data = media_read(first, count);
  if (!data || mbedtls_sha256_update(&ctx, data, n)) goto out;
  check_sector += count;
  remaining -= n;
  if (remaining)
    return 1;
  if (!mbedtls_sha256_finish(&ctx, digest) && !memcmp(digest, expected_hash, 32))
    result = 0;
out:
  remaining = 0;
  mbedtls_sha256_free(&ctx);
  return result;
}
#endif

#ifndef OPENLEPUS_RESCUE_COMPACT
int media_store(int part, int lba, int size) {
  if (!mode) return -1;
#ifdef OPENLEPUS_MEDIA_TEST
  extern int fixture_interrupt(void);
  if (fixture_interrupt() == part) return -1;
#endif
#ifdef OPENLEPUS_RECOVERY
  if (part == 4 || (part >= 5 && written != payload_bytes)) return -1;
  if (mode == 2 && part != (slot == A ? 7 : 8)) return -1;
#else
  if (part == 4 && (lba == A || (mode == 2 && lba == B)) &&
      size == length - 256 && size <= (B - A) * 512) {
    for (int offset = 0; offset < size; offset += CHUNK * 512) {
      int count = (size - offset) / 512;
      if (count > CHUNK) count = CHUNK;
      if (media_write(lba + offset / 512, count, bundle + 256 + offset))
        return -1;
#ifdef OPENLEPUS_MEDIA_TEST
      if (fixture_interrupt() == 40) return -1;
#endif
    }
    return 0;
  }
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
