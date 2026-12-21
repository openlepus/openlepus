// Only the second CFI bank on QEMU virt. Two 16-bit lanes per bus word.
// Each slot occupies its own 256 KiB erase block.
#include <zephyr/kernel.h>
#include <zephyr/sys/byteorder.h>
#include <zephyr/sys/device_mmio.h>
#include <zephyr/sys/sys_io.h>

#define BLOCK 0x40000
#define RECORD 116
static mm_reg_t bank;
static uint8_t *buffer;
static bool interrupt_next;

// UART-only failure injection for the disposable lab medium.
void interrupt_flash_once(void) { interrupt_next = true; }
extern uint8_t *management_buffer(int index);
extern void recover(int nonce);

void flash_start(void) {
  device_map(&bank, 0x04000000, 2 * BLOCK, K_MEM_CACHE_NONE);
  buffer = management_buffer(2);
  recover((int)k_cycle_get_32());
}

static bool ready(mm_reg_t base) {
  for (int i = 0; i < 1000; i++) {
    uint32_t status = sys_read32(base);
    if ((status & 0x00800080) == 0x00800080) {
      sys_write32(0x00ff00ff, base);
      return !(status & 0x003a003a);
    }
  }
  sys_write32(0x00ff00ff, base);
  return false;
}

// MoonBit selects the inactive slot and supplies the complete image.
// Check every word before programming the final commit word.
int flash_io(int write, int slot) {
  if (slot < 0 || slot > 1)
    return 0;
  mm_reg_t base = bank + slot * BLOCK;
  if (!write) {
    for (int i = 0; i < RECORD; i += 4)
      sys_put_le32(sys_read32(base + i), buffer + i);
    return 1;
  }
  sys_write32(0x00500050, base);
  sys_write32(0x00200020, base);
  sys_write32(0x00d000d0, base);
  if (!ready(base))
    return 0;
  for (int i = 0; i < RECORD; i += 4)
    if (sys_read32(base + i) != UINT32_MAX)
      return 0;
  for (int i = 0; i < RECORD; i += 4) {
    if (interrupt_next && i == 60) {
      interrupt_next = false;
      return 0;
    }
    uint32_t word = sys_get_le32(buffer + i);
    sys_write32(0x00400040, base + i);
    sys_write32(word, base + i);
    if (!ready(base) || sys_read32(base + i) != word)
      return 0;
  }
  return 1;
}
