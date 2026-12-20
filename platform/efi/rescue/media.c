// Access to whole, present VirtIO media on the QEMU lab board.
#include <efi.h>
extern EFI_BOOT_SERVICES *boot_services(void);
#ifdef OPENLEPUS_RESCUE_DHCP
extern void pump_network(void);
#endif
static EFI_BLOCK_IO_PROTOCOL *disk;
static EFI_PHYSICAL_ADDRESS buffer;
enum { PAGES = 32, BLOCKS = PAGES * 4096 / 512, SECTORS = 145 * 2048 };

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
  if (disk->Media->BlockSize != 512 || disk->Media->LastBlock != SECTORS - 1 ||
      disk->Media->IoAlign > 4096)
    return 3;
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
      disk->ReadBlocks(disk, disk->Media->MediaId, lba, 512, (void *)buffer))
    return -1;
  boot_services()->CopyMem(dst, (void *)buffer, 512);
  return 0;
}

int media_is_blank(void) {
  for (UINTN pos = 0; pos < SECTORS; pos += BLOCKS) {
#ifdef OPENLEPUS_RESCUE_DHCP
    // Service a frame and the event stream every MiB. The HTTP parser
    // keeps ownership of this scan until the entire read is complete.
    if (pos % (8 * BLOCKS) == 0)
      pump_network();
#endif
    if (disk->ReadBlocks(disk, disk->Media->MediaId, pos, BLOCKS * 512,
                         (void *)buffer))
      return -1;
    for (UINTN i = 0; i < BLOCKS * 512 / sizeof(UINT64); i++)
      if (((UINT64 *)buffer)[i])
        return 0;
  }
  return 1;
}

#ifdef OPENLEPUS_INSTALL
// EFI may impose alignment constraints on both reads and writes.
unsigned char *media_read(unsigned lba, unsigned count) {
  if (!disk || !count || count > BLOCKS || lba > SECTORS - count ||
      disk->ReadBlocks(disk, disk->Media->MediaId, lba, count * 512, (void *)buffer))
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
  if (disk->WriteBlocks(disk, disk->Media->MediaId, lba, count * 512, (void *)buffer) ||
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
