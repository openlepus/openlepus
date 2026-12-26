// The firmware pump owns all lwIP calls. MoonBit borrows one complete
// message and copies its local answer before returning to this adapter.
#include "service.h"
#include <lwip/ip.h>
#include <lwip/sys.h>
#include <lwip/tcp.h>
#include <lwip/udp.h>
#include <string.h>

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
static ip_addr_t peer;
static u16_t peer_port;
static int received = -1;
_Static_assert(sizeof(datagram) + sizeof(answer) + sizeof(peers) +
               sizeof(peer) + sizeof(peer_port) + sizeof(received) <= 8192,
               "DNS transport storage exceeds 8 KiB");

static void receive_udp(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                        const ip_addr_t *address, u16_t port) {
  // lwIP can deliver broadcasts even with a specific local bind. The source
  // address may point into the pbuf and must survive its release.
  peer = *address;
  UINT16 n = p->tot_len;
  int accept = port && ip_addr_eq(ip_current_dest_addr(), &pcb->local_ip) &&
               n <= sizeof(datagram) && pbuf_copy_partial(p, datagram, n, 0) == n;
  pbuf_free(p);
  if (!accept)
    return;
  peer_port = port;
  received = n;
}

int take_datagram(void) {
  int size = received;
  received = -1;
  return size;
}
void *dns_input(int index) { return index < 0 ? datagram : peers[index].rx + 2; }
void *dns_output(void) { return answer; }

void reply_datagram(int size) {
  struct pbuf *p;
  if (!size)
    return;
  if (size < 0 || size > REPLY) {
    COUNT_PROBE(errors);
    return;
  }
  p = pbuf_alloc(PBUF_TRANSPORT, size, PBUF_RAM);
  if (p && pbuf_take(p, answer, size) == ERR_OK &&
      udp_sendto(udp, p, &peer, peer_port) == ERR_OK)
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

// No lwIP input runs between a snapshot and its consumption.
int dns_snapshot(int index, UINT32 now, UINT32 *state) {
  struct client *slot = &peers[index];
  if (!slot->pcb)
    return 0;
  state[0] = now - slot->partial;
  state[1] = now - slot->activity;
  state[2] = slot->received;
  state[3] = slot->complete;
  state[4] = tcp_sndbuf(slot->pcb) != TCP_SND_BUF;
  state[5] = slot->ended;
  return 1;
}

void dns_prefix(int index, int offset, unsigned char *dst) {
  struct client *slot = &peers[index];
  if (offset < 0 || offset + 2 > slot->received) {
    dst[0] = dst[1] = 0;
    return;
  }
  memcpy(dst, slot->rx + offset, 2);
}
void dns_complete(int index, int length, UINT32 now) {
  peers[index].complete = length;
  peers[index].partial = now;
}
void dns_close(int index, int reason) {
  if (reason == -1)
    COUNT_PROBE(dns_expired);
  finish(&peers[index], reason != 0);
}

void reply_tcp(int index, UINT32 now, int size, int n) {
  struct client *slot = &peers[index];
  if (size <= 0 || 2 + size > slot->complete) {
    COUNT_PROBE(errors);
    finish(slot, 1);
    return;
  }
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
  received = -1;
}

int start_dns(void) {
  const ip_addr_t *address = service_address();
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
