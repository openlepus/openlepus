#include <efi.h>
#include <stddef.h>
extern EFI_BOOT_SERVICES *boot_services(void);

int rescue_entropy(void *ctx, unsigned char *out, size_t len) {
#ifdef OPENLEPUS_RESCUE_QEMU_R3
  // Only the pinned MT7986 QEMU machine implements these TRNG v2 offsets.
  // Its RNG_OUT reads use qemu_guest_getrandom_nofail. Do not use on silicon.
  volatile UINT32 *regs = (volatile UINT32 *)0x1020f000;
  UINT32 saved = regs[8];
  regs[8] = saved | 0x10;
  __asm__ volatile("dsb sy" ::: "memory");
  while (len && (regs[1] & 0x10)) {
    UINT32 word = regs[12];
    for (unsigned i = 0; i < 4 && len; i++, len--) {
      *out++ = (unsigned char)word;
      word >>= 8;
    }
  }
  regs[8] = saved;
  return len ? -1 : 0;
#else
  EFI_GUID id = EFI_RNG_PROTOCOL_GUID;
  EFI_RNG_PROTOCOL *rng = NULL;
  if (boot_services()->LocateProtocol(&id, NULL, (void **)&rng) || !rng)
    return -1;
  return rng->GetRNG(rng, NULL, len, out) ? -1 : 0;
#endif
}
