// Test firmware only. The raw lwIP callbacks and timer share one pump.
#include <string.h>
#include "service.h"
#include <lwip/sys.h>
#include <lwip/netif.h>
#include <lwip/udp.h>

static struct udp_pcb *listener;
struct destination {
  ip_addr_t address;
  u16_t port;
};
static struct destination pending, source;
static unsigned char request[4];
static u32_t received_at;

static err_t send_reply(const unsigned char *bytes, const struct destination *peer) {
  struct pbuf *p = pbuf_alloc(PBUF_TRANSPORT, sizeof(request), PBUF_RAM);
  if (!p)
    return ERR_MEM;
  // PBUF_RAM owns a contiguous payload for this four-byte reply.
  MEMCPY(p->payload, bytes, sizeof(request));
  err_t result = udp_sendto_if_src(listener, p, &peer->address, peer->port,
                                   netif_default, service_address());
  pbuf_free(p);
  return result;
}

static void receive(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                    const ip_addr_t *address, u16_t port) {
  // Both the payload and the source address may point into the receive chain.
  // Only an accepted request can change the timer's destination.
  if (port && p->tot_len == sizeof(request) &&
      pbuf_copy_partial(p, request, sizeof(request), 0) == sizeof(request)) {
    received_at = sys_now();
    source = (struct destination){*address, port};
  }
  pbuf_free(p);
}

int probe_input(unsigned char *data, u32_t *stamp) {
  if (!source.port) return 0;
  memcpy(data, request, sizeof(request));
  *stamp = received_at;
  return 1;
}

// Only MoonBit advances the pending reply. These endpoints never escape lwIP.
int probe_send(const unsigned char *bytes, int delayed) {
  if (send_reply(bytes, delayed ? &pending : &source) != ERR_OK) {
    COUNT_PROBE(errors);
    return 0;
  }
  if (delayed) COUNT_PROBE(timers);
  else COUNT_PROBE(requests);
  return 1;
}

void probe_accept(void) { pending = source; }
void probe_clear(void) { pending = (struct destination){0}; }
void probe_consumed(void) { source.port = 0; }

void stop_probe(void) {
  source.port = 0;
  pending = (struct destination){0};
  if (listener) {
    udp_remove(listener);
    listener = NULL;
  }
}

int bind_probe(void) {
  const ip_addr_t *address = service_address();
  listener = udp_new();
  if (!listener || udp_bind(listener, address, 19244) != ERR_OK)
    return -1;
  udp_recv(listener, receive, NULL);
  return 0;
}

#ifdef OPENLEPUS_RESCUE_METRICS
void probe_seed_destination(void) {
  pending = (struct destination){*service_address(), 19244};
}
int probe_transport_clear(void) { return !listener && !pending.port; }
#endif

void probe_failed(void) { COUNT_PROBE(errors); }
