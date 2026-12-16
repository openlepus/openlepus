#pragma once
#include <efi.h>
#include <lwip/ip_addr.h>

#ifdef OPENLEPUS_RESCUE_DHCP
int dhcp_start(UINT64 now, int dns_ready);
int dhcp_tick(UINT64 now);
int dhcp_receive(UINT64 now, void *input, int size);
int dhcp_arp(UINT64 now, void *input);
int dhcp_poll(UINT64 now, int status);
int dhcp_send(const void *data, int size);
UINT64 dhcp_millis(void);
int dhcp_stop(void);
#endif

#ifdef OPENLEPUS_RESCUE_DNS
int start_dns(const ip_addr_t *address);
void poll_dns(void);
void stop_dns(void);
#endif

#ifdef OPENLEPUS_RESCUE_PROBE
int start_probe(const ip_addr_t *address);
void poll_probe(void);
void stop_probe(void);
#endif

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
