// Freestanding Native runtime adapter. Firmware owns the heap until
// ResetSystem. Account for requested payload bytes, excluding bookkeeping and
// EFI overhead.
#include "moonbit.h"
#include <efi.h>
#define HEAP_LIMIT (64 * 1024)
static EFI_SYSTEM_TABLE *st;
static EFI_HANDLE image_handle;
void rescue_console(CHAR16 *text) { st->ConOut->OutputString(st->ConOut, text); }
EFI_BOOT_SERVICES *boot_services(void) { return st->BootServices; }
EFI_HANDLE application_handle(void) { return image_handle; }
#ifdef OPENLEPUS_RESCUE_FACTORY
int rescue_boot_options(unsigned char *out) {
  EFI_GUID guid = EFI_LOADED_IMAGE_PROTOCOL_GUID;
  EFI_LOADED_IMAGE *image = NULL;
  if (st->BootServices->HandleProtocol(image_handle, &guid, (void **)&image) ||
      !image || !image->LoadOptions || image->LoadOptionsSize != 36)
    return -1;
  st->BootServices->CopyMem(out, image->LoadOptions, 36);
  return 0;
}
#endif
EFI_SIMPLE_TEXT_OUT_PROTOCOL *boot_console(void) { return st->ConOut; }
// Native foreign libraries initialize the runtime and managed globals once.
extern void moonbit_init(void);
extern int openlepus_main(void);
extern void moonbit_allocator_init(void);
void moonbit_runtime_init(int ac, char **av) { moonbit_allocator_init(); }
void moonbit_eprintln(void *s) {
  st->ConOut->OutputString(st->ConOut, L"OpenLepus Rescue: runtime error\r\n");
}
_Noreturn void moonbit_panic(void) {
  st->ConOut->OutputString(st->ConOut, L"OpenLepus Rescue: fatal error\r\n");
  st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_ABORTED, 0, 0);
  for (;;) {
  }
}
static UINTN live, peak, calls;
#ifdef OPENLEPUS_RESCUE_METRICS
void rescue_heap(UINT32 *current, UINT32 *maximum) {
  *current = live;
  *maximum = peak;
}
#endif
static void show(UINTN val) {
  CHAR16 text[] = L"0000000000\r\n";
  for (int i = 9; i >= 0; --i) {
    text[i] = 48 + (val % 10);
    val /= 10;
  }
  st->ConOut->OutputString(st->ConOut, text);
}
void *malloc(UINTN n) {
  UINTN *p = 0;
  if (n > HEAP_LIMIT - live ||
      st->BootServices->AllocatePool(EfiLoaderData, n + 16, (void **)&p))
    moonbit_panic();
  p[0] = n;
  live += n;
  calls++;
  if (live > peak)
    peak = live;
  return p + 2;
}
void free(void *p) {
  if (p) {
    UINTN *base = (UINTN *)p - 2;
    live -= base[0];
    if (st->BootServices->FreePool(base))
      moonbit_panic();
  }
}
void *memset(void *p, int c, UINTN n) {
  st->BootServices->SetMem(p, n, c);
  return p;
}
void *memmove(void *p, const void *q, UINTN n) {
  st->BootServices->CopyMem(p, (void *)q, n);
  return p;
}
void *memcpy(void *p, const void *q, UINTN n) { return memmove(p, q, n); }
int memcmp(const void *p, const void *q, UINTN n) {
  const UINT8 *a = p, *b = q;
  while (n--) {
    if (*a != *b)
      return *a - *b;
    a++;
    b++;
  }
  return 0;
}
int printf(const char *f, ...) {
  moonbit_panic();
  return 0;
}
EFI_STATUS efi_main(EFI_HANDLE h, EFI_SYSTEM_TABLE *t) {
  st = t;
  image_handle = h;
#ifdef OPENLEPUS_EARLY_EFI
  // A firmware-provided application can run before the boot manager connects
  // the network and block controllers. Let their firmware drivers bind first.
  EFI_HANDLE *handles = NULL;
  UINTN count = 0;
  if (t->BootServices->LocateHandleBuffer(AllHandles, NULL, NULL, &count,
                                          &handles))
    moonbit_panic();
  for (UINTN i = 0; i < count; ++i)
    t->BootServices->ConnectController(handles[i], NULL, NULL, TRUE);
  t->BootServices->FreePool(handles);
#endif
#ifdef OPENLEPUS_RESCUE
  extern void network_init(EFI_SYSTEM_TABLE *);
  network_init(t);
#else
  t->ConOut->OutputString(t->ConOut, L"PROBE START\r\n");
#endif
  moonbit_init();
#ifdef OPENLEPUS_DIRECT_BOOT
  extern int openlepus_boot(void);
  openlepus_boot();
#endif
#ifdef OPENLEPUS_RESCUE
  t->ConOut->OutputString(t->ConOut, L"OpenLepus EFI: Web Rescue\r\n");
#endif
  if (openlepus_main())
    moonbit_panic();
#ifdef OPENLEPUS_RESCUE
  moonbit_panic();
#else
  t->ConOut->OutputString(t->ConOut, L"peak bytes ");
  show(peak);
  t->ConOut->OutputString(t->ConOut, L"live bytes ");
  show(live);
  t->ConOut->OutputString(t->ConOut, L"allocations ");
  show(calls);
  if (!peak || live > 1024)
    moonbit_panic();
  t->ConOut->OutputString(t->ConOut, L"PROBE PASS\r\n");
  t->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, 0);
  return EFI_SUCCESS;
#endif
}

int moonbit_rt_get_random(moonbit_bytes_t p) {
  // Match the native runtime contract: zero means secure bytes were filled;
  // nonzero reports unavailable entropy. Callers decide whether it is required.
#if defined(OPENLEPUS_RESCUE_MT7986) || defined(OPENLEPUS_RESCUE_QEMU_R3)
  // The SD boot firmware may lack EFI_RNG_PROTOCOL. Use the same board
  // source as TLS even when the runtime requests bytes before TLS starts.
  extern int rescue_entropy(void *, unsigned char *, size_t);
  if (rescue_entropy(NULL, p, Moonbit_array_length(p))) {
    rescue_console(L"Rescue: board entropy unavailable\r\n");
    return -1;
  }
#else
  EFI_GUID id = EFI_RNG_PROTOCOL_GUID;
  EFI_RNG_PROTOCOL *r = 0;
  if (st->BootServices->LocateProtocol(&id, 0, (void **)&r)) {
    st->ConOut->OutputString(st->ConOut, L"Rescue: EFI RNG protocol unavailable\r\n");
    return -1;
  }
  if (r->GetRNG(r, 0, Moonbit_array_length(p), p)) {
    st->ConOut->OutputString(st->ConOut, L"Rescue: EFI RNG request failed\r\n");
    return -1;
  }
#endif
  return 0;
}

#ifdef OPENLEPUS_MEDIA_TEST
void fixture_report(int code) {
  st->ConOut->OutputString(st->ConOut, L"MEDIA RESULT ");
  show(code);
}
#endif

#ifdef OPENLEPUS_RECOVERY
void restart_board(void) {
  extern UINTN upload_peak(void);
  st->ConOut->OutputString(st->ConOut, L"Rescue upload pages bytes ");
  show(upload_peak());
  st->ConOut->OutputString(st->ConOut, L"Rescue peak heap ");
  show(peak);
  st->RuntimeServices->ResetSystem(EfiResetCold, EFI_SUCCESS, 0, 0);
  moonbit_panic();
}
#endif

// Frame points into the firmware pump. Neither side retains the borrowed buffer.
void *frame_in(moonbit_bytes_t dst, void *src, uint64_t n) { return memcpy(dst, src, n); }
void *frame_out(void *dst, moonbit_bytes_t src, uint64_t n) { return memcpy(dst, src, n); }
