// Access to one whole, present device. The image selects the layout.
#include <efi.h>
extern EFI_BOOT_SERVICES *boot_services(void);
static EFI_BLOCK_IO_PROTOCOL *disk;
static UINT32 opened_id;
static EFI_PHYSICAL_ADDRESS buffer;
enum { PAGES = 32, BLOCKS = PAGES * 4096 / 512 };
#ifdef OPENLEPUS_RESCUE_COMPACT
#define SECTORS (240 * 2048)
#else
#define SECTORS (145 * 2048)
#endif

int media_open(void) {
  EFI_BOOT_SERVICES *bs = boot_services();
  EFI_GUID id = EFI_BLOCK_IO_PROTOCOL_GUID;
  EFI_HANDLE *list = NULL;
  UINTN count = 0;
  EFI_STATUS rc = bs->LocateHandleBuffer(ByProtocol, &id, NULL, &count, &list);
  if (rc == EFI_NOT_FOUND)
    return 0;
  if (rc)
    return -1;
  int result = 0;
  for (UINTN i = 0; i < count; i++) {
    EFI_BLOCK_IO_PROTOCOL *dev = NULL;
    if (bs->HandleProtocol(list[i], &id, (void **)&dev) || !dev ||
        !dev->Media) {
      result = -1;
      break;
    }
    if (dev->Media->LogicalPartition || !dev->Media->MediaPresent)
      continue;
    if (result == 1) {
      result = 2;
      break;
    }
    result = 1;
    disk = dev;
  }
  bs->FreePool(list);
  if (result != 1)
    return result;
  if (disk->Media->BlockSize != 512 ||
#ifdef OPENLEPUS_RESCUE_COMPACT
      disk->Media->LastBlock < SECTORS - 1 ||
#else
      disk->Media->LastBlock != SECTORS - 1 ||
#endif
      disk->Media->IoAlign > 4096)
    return 3;
  opened_id = disk->Media->MediaId;
  // Block I/O buffers must satisfy the firmware's page alignment constraints.
  if (bs->AllocatePages(AllocateAnyPages, EfiLoaderData, PAGES, &buffer))
    return -1;
  return 1;
}

void media_close(void) {
  boot_services()->FreePages(buffer, PAGES);
  buffer = 0;
  disk = NULL;
}

int media_sector(int lba, unsigned char *dst) {
  if ((unsigned)lba >= SECTORS ||
      disk->ReadBlocks(disk, opened_id, lba, 512, (void *)buffer))
    return -1;
  boot_services()->CopyMem(dst, (void *)buffer, 512);
  return 0;
}

#ifdef OPENLEPUS_RESCUE_COMPACT
extern int mbedtls_sha256(const unsigned char *, UINTN, unsigned char *, int);
int media_digest(unsigned lba, unsigned count, unsigned char *digest) {
  if (!disk || !count || count > BLOCKS || lba > SECTORS - count ||
      disk->ReadBlocks(disk, opened_id, lba, count * 512, (void *)buffer))
    return -1;
  return mbedtls_sha256((void *)buffer, count * 512, digest, 0);
}
#endif

int media_is_blank(int first) {
  static UINTN cursor;
  if (first)
    cursor = 0;
#ifdef OPENLEPUS_RESCUE_DHCP
  if (first)
    return 2;
#endif
  for (; cursor < SECTORS; cursor += BLOCKS) {
    UINTN pos = cursor;
    if (disk->ReadBlocks(disk, opened_id, pos, BLOCKS * 512,
                         (void *)buffer))
      return -1;
    for (UINTN i = 0; i < BLOCKS * 512 / sizeof(UINT64); i++)
      if (((UINT64 *)buffer)[i])
        return 0;
#ifdef OPENLEPUS_RESCUE_DHCP
    if ((pos + BLOCKS) % (8 * BLOCKS) == 0 && pos + BLOCKS < SECTORS) {
      cursor += BLOCKS;
      return 2;
    }
#endif
  }
  return 1;
}

#ifdef OPENLEPUS_INSTALL
// EFI may impose alignment constraints on both reads and writes.
unsigned char *media_read(unsigned lba, unsigned count) {
  if (!disk || !count || count > BLOCKS || lba > SECTORS - count ||
      disk->ReadBlocks(disk, opened_id, lba, count * 512, (void *)buffer))
    return NULL;
  return (unsigned char *)buffer;
}

int media_writable(void) {
  return disk && !disk->Media->ReadOnly && disk->Media->MediaPresent;
}

int media_write(unsigned lba, unsigned count, const unsigned char *data) {
  if (!media_writable() || !count || count > BLOCKS || lba > SECTORS - count)
    return -1;
  boot_services()->CopyMem((void *)buffer, (void *)data, count * 512);
  if (disk->WriteBlocks(disk, opened_id, lba, count * 512, (void *)buffer) ||
      disk->FlushBlocks(disk))
    return -1;
  // Poison the buffer so an empty read cannot pass as verification.
  boot_services()->SetMem((void *)buffer, count * 512, data[0] ^ 255);
  if (!media_read(lba, count))
    return -1;
  for (unsigned i = 0; i < count * 512; ++i)
    if (((unsigned char *)buffer)[i] != data[i])
      return -1;
  return 0;
}
#endif
