// Only linked into the offline QEMU fixture. No network listener.
#include <efi.h>
static const UINT32 *args = (const UINT32 *)0x48000000;
int fixture_action(void) { return args[1]; }
int fixture_size(void) {
  extern int stage_bind(const unsigned char *, int);
  return stage_bind((const unsigned char *)(args + 4), args[0]);
}
int fixture_interrupt(void) { return args[2]; }
