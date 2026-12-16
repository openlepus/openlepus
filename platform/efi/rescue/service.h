#pragma once
#include <efi.h>
#include <lwip/ip_addr.h>

#ifdef OPENLEPUS_RESCUE_DHCP
int dhcp_start(UINT64 now);
int dhcp_tick(UINT64 now);
int dhcp_receive(UINT64 now, void *input, int size, void *output);
int dhcp_stop(void);
#endif

#ifdef OPENLEPUS_RESCUE_PROBE
int start_probe(const ip_addr_t *address);
void poll_probe(void);
void stop_probe(void);
#endif

#ifdef OPENLEPUS_RESCUE_METRICS
struct probe_counts {
  UINT32 requests, timers, errors;
};
extern struct probe_counts probe_counts;
void sample_rescue(EFI_SIMPLE_TEXT_OUT_PROTOCOL *out);
#define COUNT_PROBE(field) (++probe_counts.field)
#else
#define COUNT_PROBE(field) ((void)0)
#endif
