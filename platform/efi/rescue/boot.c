// SPDX-License-Identifier: Apache-2.0
// Direct-layout Linux handoff through standard UEFI services.
#include <efi.h>
#include "../slot-root.h"
#include <mbedtls/sha256.h>
#include <string.h>

#define TEXT_LEN(s) (sizeof(s) / sizeof((s)[0]) - 1)

extern EFI_BOOT_SERVICES *boot_services(void);
extern EFI_HANDLE application_handle(void);
extern EFI_SIMPLE_TEXT_OUT_PROTOCOL *boot_console(void);
extern unsigned char *media_read(unsigned, unsigned);

static EFI_GUID loaded_id = EFI_LOADED_IMAGE_PROTOCOL_GUID;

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

// Return mismatch diagnostics to the caller after releasing firmware pages.
static int verify_payload(const UINT8 *data, UINTN size, const UINT8 *expected,
                          UINT8 *actual, int component) {
  if (mbedtls_sha256(data, size, actual, 0))
    return -1;
  return memcmp(actual, expected, 32) ? component : 0;
}

// The validated sector stays borrowed until StartImage returns.
int direct_boot_start(int slot, int trial, unsigned start, unsigned archive_sector,
                      unsigned kernel, unsigned archive, const UINT8 *header,
                      UINT8 *actual) {
  int result = -1;
  EFI_BOOT_SERVICES *bs = boot_services();
  EFI_PHYSICAL_ADDRESS kernel_address = 0;
  UINTN kernel_pages = (kernel + 4095) / 4096;
  EFI_PHYSICAL_ADDRESS archive_address = 0;
  UINTN archive_pages = (archive + 4095) / 4096;
  EFI_HANDLE child = NULL;
  if (bs->AllocatePages(AllocateAnyPages, EfiLoaderData, kernel_pages,
                        &kernel_address))
    return -1;
  if (bs->AllocatePages(AllocateAnyPages, EfiLoaderData, archive_pages,
                        &archive_address))
    goto done;
  if (read_payload(start + 1, kernel, (UINT8 *)kernel_address))
    goto done;
  logline(L"OpenLepus EFI: kernel read\r\n");
  result = verify_payload((UINT8 *)kernel_address, kernel, header + 32,
                          actual, 1);
  if (result) goto done;
  result = -1;
  logline(L"OpenLepus EFI: kernel verified\r\n");
  if (read_payload(archive_sector, archive,
                   (UINT8 *)archive_address))
    goto done;
  logline(L"OpenLepus EFI: archive read\r\n");
  result = verify_payload((UINT8 *)archive_address, archive, header + 64,
                          actual, 2);
  if (result) goto done;
  result = -1;
  logline(L"OpenLepus EFI: archive verified\r\n");
  bs->FreePages(archive_address, archive_pages);
  archive_address = 0;
  if (bs->LoadImage(FALSE, application_handle(), NULL, (void *)kernel_address,
                    kernel, &child))
    goto done;
  EFI_LOADED_IMAGE *image = NULL;
  if (bs->HandleProtocol(child, &loaded_id, (void **)&image))
    goto done;
  // Keep the existing direct-layout boot-context ABI for installed images.
  // This marker identifies the image contract, not the external firmware.
#define ARGS                                                                   \
  L"console=ttyAMA0 earlycon=pl011,0x09000000 panic=3 "           \
  L"OPENLEPUS_ROLE=router OPENLEPUS_BOOT=uboot OPENLEPUS_SLOT="
#define TRIAL_ARGS ARGS L"A OPENLEPUS_TRY="
  CHAR16 options[] = TRIAL_ARGS L"0" SLOT_TABLE;
  if (!slot_table(options + TEXT_LEN(TRIAL_ARGS L"0" SLOT_ROOT), archive_sector, archive))
    goto done;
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
  if (archive_address)
    bs->FreePages(archive_address, archive_pages);
  bs->FreePages(kernel_address, kernel_pages);
  return result;
}
