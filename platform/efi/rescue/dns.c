// The firmware pump owns all lwIP calls. MoonBit borrows one complete
// message and copies its local answer before returning to this adapter.
#include "service.h"
#include <lwip/ip.h>
#include <lwip/sys.h>
#include <lwip/tcp.h>
#include <lwip/udp.h>
#include <string.h>

extern int dns_start(void);
extern int dns_stop(void);
extern int dns_tcp_length(int high, int low, int available);
extern int dns_tcp_poll(UINT32 partial_ms, UINT32 idle_ms, int received,
                        int complete, int pending, int ended);
extern int dns_answer(void *input, int size, int tcp, void *output, int capacity);

enum { LIMIT = 1232, REPLY = 512, PEERS = 2 };
static struct udp_pcb *udp;
static struct tcp_pcb *listener;
static UINT8 datagram[LIMIT], answer[2 + REPLY];
struct client {
  struct tcp_pcb *pcb;
  UINT32 partial, activity;
  UINT16 received, complete;
  int ended;
  // One incomplete maximum frame and the next segment, which may contain
  // the rest of that frame followed by several further queries.
  UINT8 rx[2 + LIMIT + TCP_MSS];
};
static struct client peers[PEERS];
_Static_assert(sizeof(datagram) + sizeof(answer) + sizeof(peers) <= 8192,
               "DNS transport storage exceeds 8 KiB");

static void receive_udp(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                        const ip_addr_t *address, u16_t port) {
  // lwIP can deliver broadcasts even with a specific local bind. The source
  // address may point into the pbuf and must survive its release.
  ip_addr_t peer = *address;
  UINT16 n = p->tot_len;
  int accept = port && ip_addr_eq(ip_current_dest_addr(), &pcb->local_ip) &&
               n <= sizeof(datagram) && pbuf_copy_partial(p, datagram, n, 0) == n;
  pbuf_free(p);
  if (!accept)
    return;
  int size = dns_answer(datagram, n, 0, answer, REPLY);
  if (!size)
    return;
  if (size < 0 || size > REPLY) {
    COUNT_PROBE(errors);
    return;
  }
  p = pbuf_alloc(PBUF_TRANSPORT, size, PBUF_RAM);
  if (p && pbuf_take(p, answer, size) == ERR_OK &&
      udp_sendto(pcb, p, &peer, port) == ERR_OK)
    COUNT_PROBE(dns_udp);
  else
    COUNT_PROBE(errors);
  if (p)
    pbuf_free(p);
}

// An error callback runs after lwIP freed the PCB. Detach it before a
// deliberate close so the slot is released exactly once.
static void lost(void *arg, err_t error) {
  struct client *slot = arg;
  slot->pcb = NULL;
#ifdef OPENLEPUS_RESCUE_METRICS
  --probe_counts.dns_active;
#endif
}
static void finish(struct client *slot, int reset) {
  struct tcp_pcb *pcb = slot->pcb;
  tcp_arg(pcb, NULL);
  tcp_recv(pcb, NULL);
  tcp_err(pcb, NULL);
  lost(slot, ERR_OK);
  if (reset || tcp_close(pcb) != ERR_OK)
    tcp_abort(pcb);
}
static err_t receive_tcp(void *arg, struct tcp_pcb *pcb, struct pbuf *p,
                         err_t error) {
  struct client *slot = arg;
  if (!p) {
    slot->ended = 1;
    return ERR_OK;
  }
  if (p->tot_len > sizeof(slot->rx) - slot->received)
    return ERR_MEM; // lwIP retries once earlier frames have been consumed.
  UINT32 now = sys_now();
  if (slot->received == slot->complete)
    slot->partial = now;
  slot->received += pbuf_copy_partial(p, slot->rx + slot->received, p->tot_len, 0);
  pbuf_free(p);
  // Frame only the new bytes. The first byte of a partial prefix or body
  // starts an absolute deadline, including a tail behind complete queries.
  while (slot->complete + 2 <= slot->received) {
    const UINT8 *prefix = slot->rx + slot->complete;
    int size = dns_tcp_length(prefix[0], prefix[1], slot->received - slot->complete);
    if (size < 0 || size > LIMIT) {
      finish(slot, 1);
      return ERR_ABRT;
    }
    if (!size)
      break;
    slot->complete += 2 + size;
    slot->partial = now;
  }
  return ERR_OK;
}
static err_t accept_tcp(void *arg, struct tcp_pcb *pcb, err_t error) {
  if (!pcb)
    return ERR_MEM;
  for (unsigned i = 0; i < PEERS; ++i) {
    struct client *slot = &peers[i];
    if (slot->pcb)
      continue;
    slot->pcb = pcb;
    slot->activity = sys_now();
    slot->received = slot->complete = slot->ended = 0;
    tcp_arg(pcb, slot);
    tcp_recv(pcb, receive_tcp);
    tcp_err(pcb, lost);
#ifdef OPENLEPUS_RESCUE_METRICS
    if (++probe_counts.dns_active > probe_counts.dns_peak)
      probe_counts.dns_peak = probe_counts.dns_active;
#endif
    return ERR_OK;
  }
  COUNT_PROBE(dns_full);
  tcp_abort(pcb);
  return ERR_ABRT;
}

static void reply_tcp(struct client *slot, UINT32 now) {
  int size = dns_tcp_length(slot->rx[0], slot->rx[1], slot->complete);
  if (size <= 0 || 2 + size > slot->complete) {
    COUNT_PROBE(errors);
    finish(slot, 1);
    return;
  }
  int n = dns_answer(slot->rx + 2, size, 1, answer, sizeof(answer));
  slot->activity = now;
  slot->received -= 2 + size;
  slot->complete -= 2 + size;
  memmove(slot->rx, slot->rx + 2 + size, slot->received);
  tcp_recved(slot->pcb, 2 + size);
  if (!n)
    return;
  if (n > 0 && (unsigned)n <= sizeof(answer)) {
    if (tcp_write(slot->pcb, answer, n, TCP_WRITE_FLAG_COPY) == ERR_OK) {
      COUNT_PROBE(dns_tcp);
      tcp_output(slot->pcb);
      return;
    }
  }
  COUNT_PROBE(errors);
  finish(slot, 1);
}

// Service both deadlines, but submit at most one reply per pass. Slow
// readers may each hold only one unacknowledged answer in lwIP.
void poll_dns(void) {
  static unsigned next;
  UINT32 now = sys_now();
  unsigned ready = PEERS;
  for (unsigned i = 0; i < PEERS; ++i) {
    unsigned index = (next + i) % PEERS;
    struct client *slot = &peers[index];
    if (!slot->pcb)
      continue;
    int waiting = tcp_sndbuf(slot->pcb) != TCP_SND_BUF;
    int action = dns_tcp_poll(now - slot->partial, now - slot->activity,
                              slot->received, slot->complete, waiting, slot->ended);
    if (action < 0) {
      COUNT_PROBE(dns_expired);
      finish(slot, 1);
    } else if (action == 1) {
      if (ready == PEERS)
        ready = index;
    } else if (action == 2) {
      finish(slot, 0);
    }
  }
  if (ready != PEERS) {
    next = (ready + 1) % PEERS;
    reply_tcp(&peers[ready], now);
  }
}

void stop_dns(void) {
  if (udp) {
    udp_remove(udp);
    udp = NULL;
  }
  if (listener) {
    tcp_close(listener);
    listener = NULL;
  }
  for (unsigned i = 0; i < PEERS; ++i)
    if (peers[i].pcb)
      finish(&peers[i], 1);
  dns_stop();
}

int start_dns(const ip_addr_t *address) {
  if (dns_start())
    goto failed;
  udp = udp_new();
  if (!udp || udp_bind(udp, address, 53) != ERR_OK)
    goto failed;
  struct tcp_pcb *tcp = tcp_new();
  if (!tcp)
    goto failed;
  tcp_setprio(tcp, TCP_PRIO_MIN);
  if (tcp_bind(tcp, address, 53) == ERR_OK)
    listener = tcp_listen_with_backlog(tcp, PEERS);
  if (!listener) {
    tcp_close(tcp);
    goto failed;
  }
  tcp_accept(listener, accept_tcp);
  udp_recv(udp, receive_udp, NULL);
  return 0;

failed:
  stop_dns();
  return -1;
}
