// Compare separately instrumented control and probe builds. Keep reporting
// allocation-free so measurement cannot raise either allocator's peak.
#include "service.h"
#include <lwip/stats.h>
#include <lwip/sys.h>

extern void rescue_heap(UINT32 *current, UINT32 *maximum);
struct probe_counts probe_counts;

void sample_rescue(EFI_SIMPLE_TEXT_OUT_PROTOCOL *out) {
  static UINT32 start, last;
  static int started;
  UINT32 now = sys_now();
  if (!started) {
    started = 1;
    start = now;
  } else if (now - last < 1000) {
    return;
  }
  last = now;

  UINT32 live, peak;
  rescue_heap(&live, &peak);
  UINT32 errors = lwip_stats.mem.err;
  for (unsigned i = 0; i < MEMP_MAX; ++i)
    errors += lwip_stats.memp[i]->err;
  UINT32 udp_used = 0, udp_peak = 0;
#if LWIP_UDP
  udp_used = lwip_stats.memp[MEMP_UDP_PCB]->used;
  udp_peak = lwip_stats.memp[MEMP_UDP_PCB]->max;
#endif
  const struct {
    CHAR16 name[16];
    UINT32 value;
  } fields[] = {
      {L"ms", now - start},
      {L"requests", probe_counts.requests},
      {L"timers", probe_counts.timers},
      {L"errors", probe_counts.errors},
      {L"heap_live", live},
      {L"heap_peak", peak},
      {L"lwip_used", lwip_stats.mem.used},
      {L"lwip_peak", lwip_stats.mem.max},
      {L"tcp_peak", lwip_stats.memp[MEMP_TCP_PCB]->max},
      {L"udp_used", udp_used},
      {L"udp_peak", udp_peak},
#ifdef OPENLEPUS_RESCUE_DNS
      {L"dns_udp", probe_counts.dns_udp},
      {L"dns_tcp", probe_counts.dns_tcp},
      {L"dns_active", probe_counts.dns_active},
      {L"dns_peak", probe_counts.dns_peak},
      {L"dns_expired", probe_counts.dns_expired},
      {L"dns_full", probe_counts.dns_full},
#endif
      {L"alloc_errors", errors},
  };
  // Per field: space, name, equal sign and up to ten decimal digits.
  enum { count = sizeof(fields) / sizeof(fields[0]) };
  CHAR16 line[32 + count * 28] = L"RESCUE_METRICS";
  CHAR16 *p = line + sizeof(L"RESCUE_METRICS") / sizeof(CHAR16) - 1;
  for (unsigned i = 0; i < count; ++i) {
    *p++ = ' ';
    for (const CHAR16 *s = fields[i].name; *s; ++s)
      *p++ = *s;
    *p++ = '=';
    CHAR16 digits[10];
    unsigned n = 0;
    UINT32 v = fields[i].value;
    do {
      digits[n++] = '0' + v % 10;
      v /= 10;
    } while (v);
    while (n)
      *p++ = digits[--n];
  }
  *p++ = '\r';
  *p++ = '\n';
  *p = 0;
  out->OutputString(out, line);
}
