// SPDX-License-Identifier: Apache-2.0
// Direct-layout Linux handoff through standard UEFI services.
// The LoadFile2 ABI follows the existing Apache-licensed EFI loader adapter.
#include <efi.h>
#include <mbedtls/sha256.h>
#include <string.h>

#define TEXT_LEN(s) (sizeof(s) / sizeof((s)[0]) - 1)

extern EFI_BOOT_SERVICES *boot_services(void);
extern EFI_HANDLE application_handle(void);
extern EFI_SIMPLE_TEXT_OUT_PROTOCOL *boot_console(void);
extern unsigned char *media_read(unsigned, unsigned);
extern int media_write(unsigned, unsigned, const unsigned char *);

static EFI_PHYSICAL_ADDRESS archive_address;
static UINTN archive_bytes;
static EFI_GUID loaded_id = EFI_LOADED_IMAGE_PROTOCOL_GUID;
static EFI_GUID path_id = EFI_DEVICE_PATH_PROTOCOL_GUID;
static EFI_GUID file_id = {0x4006c0c1,
                           0xfcb3,
                           0x403e,
                           {0x99, 0x6d, 0x4a, 0x6c, 0x87, 0x24, 0xe0, 0x6d}};
static struct {
  VENDOR_DEVICE_PATH vendor;
  EFI_DEVICE_PATH end;
} initrd_path = {
    {{MEDIA_DEVICE_PATH, MEDIA_VENDOR_DP, {20, 0}},
     {0x5568e427,
      0x68fc,
      0x4f3d,
      {0xac, 0x74, 0xca, 0x55, 0x52, 0x31, 0xcc, 0x68}}},
    {END_DEVICE_PATH_TYPE, END_ENTIRE_DEVICE_PATH_SUBTYPE, {4, 0}}};

static void logline(CHAR16 *s) {
  boot_console()->OutputString(boot_console(), s);
}

static int read_payload(unsigned sector, UINTN bytes, UINT8 *dst) {
  UINTN blocks = (bytes + 511) / 512;
  while (blocks) {
    unsigned count = blocks > 256 ? 256 : blocks;
    const UINT8 *part = media_read(sector, count);
    if (!part)
      return -1;
    boot_services()->CopyMem(dst, (void *)part, count * 512);
    dst += count * 512;
    sector += count;
    blocks -= count;
  }
  return 0;
}

static void digest_text(const UINT8 *bytes) {
  static const CHAR16 digits[] = L"0123456789abcdef";
  CHAR16 text[65];
  for (unsigned i = 0; i < 32; ++i) {
    text[2 * i] = digits[bytes[i] >> 4];
    text[2 * i + 1] = digits[bytes[i] & 15];
  }
  text[64] = 0;
  logline(text);
}

static int verify_payload(CHAR16 *name, const UINT8 *data, UINTN size,
                          const UINT8 *expected) {
  UINT8 actual[32];
  if (mbedtls_sha256(data, size, actual, 0))
    return -1;
  if (memcmp(actual, expected, 32)) {
    logline(L"OpenLepus EFI: sha256 for ");
    logline(name);
    logline(L" ");
    digest_text(actual);
    logline(L" != ");
    digest_text(expected);
    logline(L"\r\n");
    return -1;
  }
  return 0;
}

int direct_boot_consume(void) {
  static const UINT8 empty[512];
  // media_write flushes and verifies every byte by reading the sector back.
  return media_write(9, 1, empty);
}

static EFI_STATUS EFIAPI initrd(EFI_LOAD_FILE_PROTOCOL *self,
                                EFI_DEVICE_PATH *path, BOOLEAN policy,
                                UINTN *size, void *dst) {
  if (policy)
    return EFI_UNSUPPORTED;
  if (!dst || *size < archive_bytes) {
    *size = archive_bytes;
    return EFI_BUFFER_TOO_SMALL;
  }
  *size = archive_bytes;
  boot_services()->CopyMem(dst, (void *)archive_address, archive_bytes);
  return EFI_SUCCESS;
}
static EFI_LOAD_FILE_PROTOCOL initrd_file = {initrd};

static int start_slot(int slot, int trial) {
  if ((unsigned)slot > 1 || (unsigned)trial > 1)
    return -1;
  CHAR16 checking[] = L"OpenLepus EFI: checking slot A trial=0\r\n";
  checking[TEXT_LEN(L"OpenLepus EFI: checking slot ")] += slot;
  checking[TEXT_LEN(L"OpenLepus EFI: checking slot A trial=")] += trial;
  logline(checking);
  unsigned start = 100352 + slot * 98304;
  UINT32 header[128];
  const UINT8 *raw = media_read(start, 1);
  if (!raw)
    return -1;
  boot_services()->CopyMem(header, (void *)raw, sizeof(header));
  UINTN kernel = header[1], archive = header[2];
  if (header[0] != 0x54534c4f || header[3] != 0x74726976 ||
      header[4] != 0x3436612d || header[5] != 0x4d494c4f || !kernel ||
      kernel > 16 * 1024 * 1024 || !archive || archive > 31 * 1024 * 1024 ||
      archive % 512)
    return -1;
  EFI_BOOT_SERVICES *bs = boot_services();
  EFI_PHYSICAL_ADDRESS kernel_address = 0;
  UINTN kernel_pages = (kernel + 4095) / 4096;
  UINTN archive_pages = (archive + 65536 + 4095) / 4096;
  EFI_HANDLE child = NULL, provider = NULL;
  if (bs->AllocatePages(AllocateAnyPages, EfiLoaderData, kernel_pages,
                        &kernel_address))
    return -1;
  if (bs->AllocatePages(AllocateAnyPages, EfiLoaderData, archive_pages,
                        &archive_address))
    goto done;
  if (read_payload(start + 1, kernel, (UINT8 *)kernel_address))
    goto done;
  logline(L"OpenLepus EFI: kernel read\r\n");
  if (verify_payload(L"kernel", (UINT8 *)kernel_address, kernel,
                     (UINT8 *)header + 32))
    goto done;
  logline(L"OpenLepus EFI: kernel verified\r\n");
  if (read_payload(start + 1 + (kernel + 511) / 512, archive,
                   (UINT8 *)archive_address))
    goto done;
  logline(L"OpenLepus EFI: archive read\r\n");
  if (verify_payload(L"archive", (UINT8 *)archive_address, archive,
                     (UINT8 *)header + 64))
    goto done;
  logline(L"OpenLepus EFI: archive verified\r\n");
  if (read_payload(128, 65536, (UINT8 *)archive_address + archive))
    goto done;
  archive_bytes = archive + 65536;
  if (bs->InstallMultipleProtocolInterfaces(&provider, &path_id, &initrd_path,
                                            &file_id, &initrd_file, NULL))
    goto done;
  if (bs->LoadImage(FALSE, application_handle(), NULL, (void *)kernel_address,
                    kernel, &child))
    goto done;
  EFI_LOADED_IMAGE *image = NULL;
  if (bs->HandleProtocol(child, &loaded_id, (void **)&image))
    goto done;
  // Keep the existing direct-layout boot-context ABI for installed images.
  // This marker identifies the image contract, not the external firmware.
#define ARGS                                                                   \
  L"console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init panic=3 "           \
  L"OPENLEPUS_ROLE=router OPENLEPUS_BOOT=uboot OPENLEPUS_SLOT="
#define TRIAL_ARGS ARGS L"A OPENLEPUS_TRY="
  CHAR16 options[] = TRIAL_ARGS L"0";
  options[TEXT_LEN(ARGS)] += slot;
  options[TEXT_LEN(TRIAL_ARGS)] += trial;
  image->LoadOptions = options;
  image->LoadOptionsSize = sizeof(options);
  CHAR16 mark[] = L"OpenLepus EFI: start slot A trial=0\r\n";
  mark[TEXT_LEN(L"OpenLepus EFI: start slot ")] += slot;
  mark[TEXT_LEN(L"OpenLepus EFI: start slot A trial=")] += trial;
  logline(mark);
  bs->StartImage(child, NULL, NULL);
done:
  if (child)
    bs->UnloadImage(child);
  if (provider)
    bs->UninstallMultipleProtocolInterfaces(provider, &path_id, &initrd_path,
                                            &file_id, &initrd_file, NULL);
  if (archive_address)
    bs->FreePages(archive_address, archive_pages);
  archive_address = 0;
  archive_bytes = 0;
  bs->FreePages(kernel_address, kernel_pages);
  return -1;
}

int direct_boot_start(int slot, int trial) {
  int result = start_slot(slot, trial);
  CHAR16 failed[] = L"OpenLepus EFI: failed slot A\r\n";
  if ((unsigned)slot < 2) {
    failed[TEXT_LEN(L"OpenLepus EFI: failed slot ")] += slot;
    logline(failed);
  }
  return result;
}
