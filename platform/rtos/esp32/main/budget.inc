// QEMU maps fixed SoC SRAM regardless of -m. Exclude the tail before IDF
// registers any heap, including memory released after startup. DRAM aliases
// IRAM, so the linker has already accounted for resident instruction bytes.
#include "heap_memory_layout.h"
#include "soc/soc.h"
#define GUEST_STACK_START (SOC_ROM_STACK_START - SOC_ROM_STACK_SIZE)
// The C3 QEMU ROM reserves [0x3fcdf060, 0x3fce0000) itself.
#define GUEST_ROM_START 0x3fcdf060

extern int _heap_start;
SOC_RESERVE_MEMORY_REGION((intptr_t)&_heap_start + GUEST_EARLY,
                          GUEST_STACK_START, guest_dram);
SOC_RESERVE_MEMORY_REGION(GUEST_STACK_START + GUEST_LATE, GUEST_ROM_START,
                          guest_stack);
#ifdef CONFIG_ESP_SYSTEM_ALLOW_RTC_FAST_MEM_AS_HEAP
extern int _rtc_force_slow_end, _rtc_reserved_start;
SOC_RESERVE_MEMORY_REGION((intptr_t)&_rtc_force_slow_end,
                          (intptr_t)&_rtc_reserved_start, guest_rtc);
#endif

static void check_budget(void) {
  size_t total = heap_caps_get_total_size(MALLOC_CAP_8BIT);
  printf("BUDGET raw=%u registered=%u\n", (unsigned)(GUEST_EARLY + GUEST_LATE),
         (unsigned)total);
  if (total != GUEST_EARLY + GUEST_LATE)
    abort();
}
