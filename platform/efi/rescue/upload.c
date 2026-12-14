// One bounded EFI page allocation shared by the prefix and successive blocks.
#include <efi.h>
#include "approval.h"

extern EFI_BOOT_SERVICES *boot_services(void);
extern int stage_bind(const unsigned char *, int);
static EFI_PHYSICAL_ADDRESS base;
enum { PAGES = 32 };
static UINTN peak;

int reserve_upload(const unsigned char *code, int length) {
  unsigned mismatch = 0;
  for (unsigned i = 0; i < 16; ++i)
    mismatch |= code[i] ^ approval[i];
  if (mismatch) return 1;
  if (base || length < 1792 || length > 48 * 1024 * 1024) return -1;
  if (boot_services()->AllocatePages(AllocateAnyPages, EfiLoaderData, PAGES, &base))
    return -1;
  peak = PAGES * 4096;
  stage_bind((unsigned char *)base, PAGES * 4096);
  extern void allow_upload(void);
  allow_upload();
  return 0;
}

UINTN upload_peak(void) { return peak; }

int append_upload(unsigned char *data, unsigned offset, unsigned n) {
  if (!base || offset > PAGES * 4096 || n > PAGES * 4096 - offset) return -1;
  boot_services()->CopyMem((void *)(base + offset), data, n);
  return 0;
}

void release_upload(void) {
  if (base) {
    stage_bind(NULL, 0);
    boot_services()->FreePages(base, PAGES);
    base = 0;
  }
}
