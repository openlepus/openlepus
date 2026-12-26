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
extern int media_write(unsigned, unsigned, const unsigned char *);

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

void direct_boot_check(int slot, int trial) {
  CHAR16 checking[] = L"OpenLepus EFI: checking slot A trial=0\r\n";
  checking[TEXT_LEN(L"OpenLepus EFI: checking slot ")] += slot;
  checking[TEXT_LEN(L"OpenLepus EFI: checking slot A trial=")] += trial;
  logline(checking);
}

// The validated sector stays borrowed until StartImage returns.
int direct_boot_start(int slot, int trial, unsigned start, unsigned archive_sector,
                      unsigned kernel, unsigned archive, const UINT8 *header) {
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
  if (verify_payload(L"kernel", (UINT8 *)kernel_address, kernel,
                     (UINT8 *)header + 32))
    goto done;
  logline(L"OpenLepus EFI: kernel verified\r\n");
  if (read_payload(archive_sector, archive,
                   (UINT8 *)archive_address))
    goto done;
  logline(L"OpenLepus EFI: archive read\r\n");
  if (verify_payload(L"archive", (UINT8 *)archive_address, archive,
                     (UINT8 *)header + 64))
    goto done;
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
  return -1;
}

void direct_boot_failed(int slot) {
  CHAR16 failed[] = L"OpenLepus EFI: failed slot A\r\n";
  if ((unsigned)slot < 2) {
    failed[TEXT_LEN(L"OpenLepus EFI: failed slot ")] += slot;
    logline(failed);
  }
}
