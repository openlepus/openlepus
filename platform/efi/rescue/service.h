#pragma once
#include <efi.h>
#include <lwip/ip_addr.h>

const ip_addr_t *service_address(void);

#ifdef OPENLEPUS_RESCUE_METRICS
struct probe_counts {
  UINT32 requests, timers, errors;
#ifdef OPENLEPUS_RESCUE_DNS
  UINT32 dns_udp, dns_tcp, dns_active, dns_peak, dns_expired, dns_full;
#endif
};
extern struct probe_counts probe_counts;
void sample_rescue(EFI_SIMPLE_TEXT_OUT_PROTOCOL *out);
#define COUNT_PROBE(field) (++probe_counts.field)
#else
#define COUNT_PROBE(field) ((void)0)
#endif
