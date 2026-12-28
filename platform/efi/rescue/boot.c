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

// The single boot loop owns these pages until explicit release or handoff.
static EFI_PHYSICAL_ADDRESS pages[2];
static UINTN sizes[2];

void boot_release(unsigned i) {
  if (i < 2 && sizes[i]) {
    boot_services()->FreePages(pages[i], (sizes[i] + 4095) / 4096);
    sizes[i] = 0;
  }
}

int boot_read(unsigned i, unsigned sector, unsigned size, UINT8 *actual) {
  if (i >= 2 || sizes[i] || !size || size > 48 * 1024 * 1024 ||
      boot_services()->AllocatePages(AllocateAnyPages, EfiLoaderData,
                                     (size + 4095) / 4096, &pages[i]))
    return -1;
  sizes[i] = size;
  if (read_payload(sector, size, (UINT8 *)pages[i]) ||
      mbedtls_sha256((UINT8 *)pages[i], size, actual, 0)) {
    boot_release(i);
    return -1;
  }
  return 0;
}

void direct_boot_start(int slot, int trial, unsigned archive_sector,
                       unsigned archive) {
  EFI_BOOT_SERVICES *bs = boot_services();
  EFI_HANDLE child = NULL;
  if (!sizes[0])
    return;
  if (bs->LoadImage(FALSE, application_handle(), NULL, (void *)pages[0],
                    sizes[0], &child))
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
}
