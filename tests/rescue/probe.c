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
static u32_t request, received_at;

static err_t send_reply(u32_t word) {
  struct pbuf *p = pbuf_alloc(PBUF_TRANSPORT, sizeof(word), PBUF_RAM);
  if (!p)
    return ERR_MEM;
  word = lwip_htonl(word);
  // PBUF_RAM owns a contiguous payload for this four-byte reply.
  MEMCPY(p->payload, &word, sizeof(word));
  err_t result = udp_sendto_if_src(listener, p, &pending.address, pending.port,
                                   netif_default, service_address());
  pbuf_free(p);
  return result;
}

static void receive(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                    const ip_addr_t *address, u16_t port) {
  // Both the payload and the source address may point into the receive chain.
  // Only an accepted request can change the timer's destination.
  u32_t word;
  if (port && p->tot_len == sizeof(word) &&
      pbuf_copy_partial(p, &word, sizeof(word), 0) == sizeof(word)) {
    request = lwip_ntohl(word);
    received_at = sys_now();
    source = (struct destination){*address, port};
  }
  pbuf_free(p);
}

int probe_input(u32_t *data) {
  if (!source.port)
    return 0;
  data[0] = received_at;
  data[1] = request;
  return 1;
}

int acknowledge(u32_t ack) {
  if (ack)
    pending = source;
  source.port = 0;
  if (!ack)
    return 0;
  if (send_reply(ack) == ERR_OK) {
    COUNT_PROBE(requests);
  } else {
    // Never emit a delayed reply for an acknowledgement we failed to send.
    COUNT_PROBE(errors);
    pending = (struct destination){0};
    return -1;
  }
  return 0;
}

void probe_timer(u32_t reply) {
  if (!pending.port || !reply)
    return;
  if (send_reply(reply) == ERR_OK)
    COUNT_PROBE(timers);
  else
    COUNT_PROBE(errors);
  // A disappeared peer never holds the single slot past its deadline.
  pending = (struct destination){0};
}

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
