// SPDX-License-Identifier: Apache-2.0
#include "platform.h"
#include "standalone_abi.h"
#include "moonbit.h"
#include <stddef.h>
#include <string.h>

static const struct standalone_api *api;
extern unsigned long rescue_call(uintptr_t callback, uintptr_t arg1, uintptr_t arg2);
extern char __bss_start[], __bss_end[];
extern int main(int, char **);
extern int openlepus_main(void);
extern void moonbit_allocator_init(void);

#define CALL(fn, a, b) rescue_call((uintptr_t)api->fn, (uintptr_t)(a), (uintptr_t)(b))

int rescue_net_open(unsigned char mac[6]) { return (int)CALL(net_open, mac, 0); }
int rescue_net_rx(unsigned char *dst, unsigned int cap) {
  return (int)CALL(net_rx, dst, cap);
}
int rescue_net_tx(const unsigned char *src, unsigned int size) {
  return (int)CALL(net_tx, src, size);
}
uint32_t rescue_now(void) { return (uint32_t)CALL(now_ms, 0, 0); }
int rescue_poll(void) { return (int)CALL(poll_console, 0, 0); }
void rescue_log(const char *text) { CALL(log, text, 0); }

void moonbit_runtime_init(int argc, char **argv) { moonbit_allocator_init(); }
int moonbit_rt_get_random(moonbit_bytes_t bytes) { return -1; }
void moonbit_eprintln(void *message) {
  rescue_log("OpenLepus Rescue: runtime error\n");
}
_Noreturn void moonbit_panic(void) {
  rescue_log("OpenLepus Rescue: fatal error\n");
  CALL(net_close, 0, 0);
  // A fatal runtime error cannot unwind managed frames.
  for (;;)
    rescue_poll();
}

// First-fit free list in app-owned RAM. Never allocate from the bootloader.
struct block {
  size_t size;
  struct block *next;
  int free;
} __attribute__((aligned(16)));
static _Alignas(16) unsigned char arena[256 * 1024];
static struct block *blocks;

void *malloc(size_t size) {
  if (size > sizeof(arena) - sizeof(struct block))
    moonbit_panic();
  size = (size + 15) & ~(size_t)15;
  if (!size)
    size = 16;
  for (struct block *b = blocks; b; b = b->next) {
    if (!b->free || b->size < size)
      continue;
    if (b->size - size >= sizeof(*b) + 16) {
      struct block *rest = (void *)((unsigned char *)(b + 1) + size);
      *rest = (struct block){b->size - size - sizeof(*b), b->next, 1};
      b->next = rest;
      b->size = size;
    }
    b->free = 0;
    return b + 1;
  }
  moonbit_panic();
}

void free(void *ptr) {
  if (!ptr)
    return;
  ((struct block *)ptr - 1)->free = 1;
  for (struct block *b = blocks; b && b->next;) {
    if (b->free && b->next->free) {
      b->size += sizeof(*b) + b->next->size;
      b->next = b->next->next;
    } else {
      b = b->next;
    }
  }
}

void *memset(void *ptr, int value, size_t size) {
  unsigned char *p = ptr;
  for (size_t i = 0; i < size; ++i)
    p[i] = value;
  return ptr;
}

void *memmove(void *dst, const void *src, size_t size) {
  unsigned char *d = dst;
  const unsigned char *s = src;
  if ((uintptr_t)d <= (uintptr_t)s) {
    for (size_t i = 0; i < size; ++i)
      d[i] = s[i];
  } else {
    while (size) {
      --size;
      d[size] = s[size];
    }
  }
  return dst;
}

void *memcpy(void *dst, const void *src, size_t size) {
  return memmove(dst, src, size);
}

int memcmp(const void *first, const void *second, size_t size) {
  const unsigned char *a = first, *b = second;
  for (size_t i = 0; i < size; ++i)
    if (a[i] != b[i])
      return a[i] - b[i];
  return 0;
}

int printf(const char *format, ...) { moonbit_panic(); }

int media_open(void) { return 3; } // Standalone has no block-device capability.
void media_close(void) {}
int media_sector(int lba, unsigned char *dst) { return -1; }
int media_is_blank(void) { return -1; }

static uintptr_t hex_address(const char *s) {
  uintptr_t value = 0;
  if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X'))
    s += 2;
  for (unsigned digits = 0; *s; ++s, ++digits) {
    unsigned c = (unsigned char)*s, digit;
    if (c >= '0' && c <= '9')
      digit = c - '0';
    else if ((c | 32) >= 'a' && (c | 32) <= 'f')
      digit = (c | 32) - 'a' + 10;
    else
      return 0;
    if (digits >= sizeof(value) * 2)
      return 0;
    value = (value << 4) | digit;
  }
  return value;
}

unsigned long rescue_start(int argc, char **argv) {
  if (argc != 2)
    return 1;
  uintptr_t address = hex_address(argv[1]);
  if (!address || address % _Alignof(struct standalone_api))
    return 1;
  const struct standalone_api *table = (void *)address;
  if (table->magic != STANDALONE_API_MAGIC || table->version != STANDALONE_API_VERSION ||
      table->size < sizeof(*table) || !table->net_open || !table->net_tx ||
      !table->net_rx || !table->net_close || !table->now_ms ||
      !table->poll_console || !table->log)
    return 1;
  memset(__bss_start, 0, (uintptr_t)__bss_end - (uintptr_t)__bss_start);
  api = table;
  blocks = (struct block *)arena;
  *blocks = (struct block){sizeof(arena) - sizeof(*blocks), NULL, 1};
  int result = main(0, NULL);
  if (!result)
    result = openlepus_main();
  CALL(net_close, 0, 0);
  return result;
}
