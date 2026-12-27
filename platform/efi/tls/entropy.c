#include <efi.h>
#include <stddef.h>
extern EFI_BOOT_SERVICES *boot_services(void);

int rescue_entropy(void *ctx, unsigned char *out, size_t len) {
#ifdef OPENLEPUS_RESCUE_MT7986
  // MT7986 v1 per Linux mtk-rng and clk-mt7986-infracfg. Gate 26
  // uses write-one set/clear. Restore only the state changed here.
  volatile UINT32 *infra = (volatile UINT32 *)0x10001000;
  volatile UINT32 *rng = (volatile UINT32 *)0x1020f000;
  const UINT32 gate = 1u << 26;
  UINT32 gated = infra[0x48 / 4] & gate;
  if (gated) {
    infra[0x44 / 4] = gate;
    __asm__ volatile("dsb sy" ::: "memory");
    if (infra[0x48 / 4] & gate)
      return -1;
  }
  UINT32 saved = rng[0] & 1u;
  if (!saved)
    rng[0] = 1;
  __asm__ volatile("dsb sy" ::: "memory");
  UINT32 previous = 0;
  int have_previous = 0;
  while (len) {
    unsigned tries = 0;
    while (!(rng[0] & (1u << 31)) && tries < 30) {
      boot_services()->Stall(2);
      ++tries;
    }
    if (!(rng[0] & (1u << 31)))
      break;
    UINT32 word = rng[2];
    if (have_previous && previous == word)
      break;
    previous = word;
    have_previous = 1;
    for (unsigned i = 0; i < 4 && len; i++, len--) {
      *out++ = (unsigned char)word;
      word >>= 8;
    }
  }
  if (!saved)
    rng[0] = 0;
  __asm__ volatile("dsb sy" ::: "memory");
  if (gated)
    infra[0x40 / 4] = gate;
  __asm__ volatile("dsb sy" ::: "memory");
  return len ? -1 : 0;
#elif defined(OPENLEPUS_RESCUE_QEMU_R3)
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
