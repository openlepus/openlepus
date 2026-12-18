// Test firmware only. The raw lwIP callbacks and timer share one pump.
#include "service.h"
#include <lwip/sys.h>
#include <lwip/udp.h>

extern u32_t probe_receive(u32_t now, u32_t word);
extern u32_t probe_tick(u32_t now);
// The LLVM backend returns an i32 for exported MoonBit Unit functions.
extern int probe_stop(void);
extern int probe_reset(void);
#ifdef OPENLEPUS_RESCUE_METRICS
extern int probe_selfcheck(UINT64 address);
#endif

static struct udp_pcb *listener;
struct destination {
  ip_addr_t address;
  u16_t port;
};
static struct destination pending;

static err_t send_reply(u32_t word) {
  struct pbuf *p = pbuf_alloc(PBUF_TRANSPORT, sizeof(word), PBUF_RAM);
  if (!p)
    return ERR_MEM;
  word = lwip_htonl(word);
  err_t result = pbuf_take(p, &word, sizeof(word));
  if (result == ERR_OK)
    result = udp_sendto(listener, p, &pending.address, pending.port);
  pbuf_free(p);
  return result;
}

static void receive(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                    const ip_addr_t *address, u16_t port) {
  // Both the payload and the source address may point into the receive chain.
  // Only an accepted request can change the timer's destination.
  u32_t word, ack = 0;
  if (port && p->tot_len == sizeof(word) &&
      pbuf_copy_partial(p, &word, sizeof(word), 0) == sizeof(word)) {
    ack = probe_receive(sys_now(), lwip_ntohl(word));
    if (ack)
      pending = (struct destination){*address, port};
  }
  pbuf_free(p);
  if (!ack)
    return;
  if (send_reply(ack) == ERR_OK) {
    COUNT_PROBE(requests);
  } else {
    // Never emit a delayed reply for an acknowledgement we failed to send.
    COUNT_PROBE(errors);
    probe_reset();
    pending = (struct destination){0};
  }
}

void poll_probe(void) {
  if (!pending.port)
    return;
  u32_t reply = probe_tick(sys_now());
  if (!reply)
    return;
  if (send_reply(reply) == ERR_OK)
    COUNT_PROBE(timers);
  else
    COUNT_PROBE(errors);
  // A disappeared peer never holds the single slot past its deadline.
  pending = (struct destination){0};
}

void stop_probe(void) {
  probe_stop();
  pending = (struct destination){0};
  if (listener) {
    udp_remove(listener);
    listener = NULL;
  }
}

static int bind_probe(const ip_addr_t *address) {
  listener = udp_new();
  if (!listener || udp_bind(listener, address, 19244) != ERR_OK)
    return -1;
  probe_reset();
  udp_recv(listener, receive, NULL);
  return 0;
}

#ifdef OPENLEPUS_RESCUE_METRICS
// The synchronous self-check borrows this EFI address only until start returns.
void probe_seed_destination(UINT64 address) {
  pending = (struct destination){*(const ip_addr_t *)(UINTN)address, 19244};
}
int probe_transport_clear(void) { return !listener && !pending.port; }
int probe_bind_again(UINT64 address) {
  return bind_probe((const ip_addr_t *)(UINTN)address);
}
#endif

int start_probe(const ip_addr_t *address) {
  if (bind_probe(address))
    goto failed;
#ifdef OPENLEPUS_RESCUE_METRICS
  if (!probe_selfcheck((UINT64)(UINTN)address))
    goto failed;
#endif
  return 0;

failed:
  COUNT_PROBE(errors);
  stop_probe();
  return -1;
}
