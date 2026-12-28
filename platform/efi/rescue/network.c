#ifdef OPENLEPUS_UBOOT
#include "platform.h"
#define COUNT_PROBE(field) ((void)0)
#else
#include "service.h"
#include <efi.h>
#endif
#include <stdint.h>
#include <lwip/etharp.h>
#include <lwip/init.h>
#include <lwip/tcp.h>
#include <lwip/timeouts.h>
#include <netif/ethernet.h>
#include <string.h>
#ifdef OPENLEPUS_RESCUE_TLS
#include "../tls/server.h"
int rescue_send(void *pcb, const unsigned char *buf, size_t len) {
  if (len > 65535 || tcp_write(pcb, buf, len, TCP_WRITE_FLAG_COPY) != ERR_OK)
    return -1;
  return tcp_output(pcb) == ERR_OK ? (int)len : -1;
}
#endif

#ifndef OPENLEPUS_UBOOT
static EFI_BOOT_SERVICES *bs;
static EFI_SIMPLE_TEXT_OUT_PROTOCOL *out;
static EFI_SIMPLE_NETWORK_PROTOCOL *snp;
static EFI_GUID net_id = EFI_SIMPLE_NETWORK_PROTOCOL_GUID;
extern EFI_HANDLE application_handle(void);
#else
static unsigned char mac[6];
#endif
static uint8_t tx[TCP_SND_BUF], frame[2048], packet[2048];
static uint32_t used;
static struct netif lan;
enum { PEERS = 4 }; // A request plus the page's logo, diagnostics and recovery modules.
// Queue browser preconnects and asset requests without running two installers.
struct connection {
#ifdef OPENLEPUS_RESCUE_TLS
  struct tls_peer *tls;
  uint8_t plaintext[TCP_WND];
  int ready;
#endif
  struct tcp_pcb *pcb;
  uint32_t received, accepted, consumed;
  int ended, upload;
  uint8_t rx[TCP_WND];
};
static struct connection peers[PEERS];
static struct connection *active;
#ifdef OPENLEPUS_UBOOT
void port_assert(void) {
  extern void moonbit_panic(void);
  moonbit_panic();
}
u32_t sys_now(void) { return rescue_now(); }
static int frame_ready(void) { return 1; }
static err_t send_frame(size_t size) {
  return rescue_net_tx(frame, size) == 0 ? ERR_OK : ERR_IF;
}
#else
static void logline(CHAR16 *s) { out->OutputString(out, s); }
void port_assert(void) {
  logline(L"lwIP assertion\r\n");
  for (;;)
    bs->Stall(100000);
}
static UINT64 counter(UINT64 units) {
  UINT64 t, f;
  __asm__ volatile("mrs %0, cntvct_el0" : "=r"(t));
  __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(f));
  return t / (f / units);
}
u32_t sys_now(void) { return counter(1000); }
// Transmit is asynchronous. Even after a timeout, neither producer may
// overwrite the frame until SNP returns this exact buffer via GetStatus.
static int tx_pending;
static int frame_ready(void) {
  void *done = NULL;
  if (tx_pending && !snp->GetStatus(snp, NULL, &done) && done == frame)
    tx_pending = 0;
  return !tx_pending;
}
static err_t send_frame(UINTN size) {
  if (snp->Transmit(snp, 0, size, frame, NULL, NULL, NULL))
    return ERR_IF;
  tx_pending = 1;
  for (int i = 0; i < 500; i++) {
    if (frame_ready())
      return ERR_OK;
    bs->Stall(100);
  }
  logline(L"SNP TX timeout\r\n");
  return ERR_IF;
}
#endif
static err_t output(struct netif *n, struct pbuf *p) {
  if (p->tot_len > sizeof(frame))
    return ERR_BUF;
  if (!frame_ready())
    return ERR_IF;
  pbuf_copy_partial(p, frame, p->tot_len, 0);
  return send_frame(p->tot_len);
}
static err_t net_init(struct netif *n) {
  n->name[0] = 'e';
  n->name[1] = '0';
  n->mtu = 1500;
  n->hwaddr_len = 6;
#ifdef OPENLEPUS_UBOOT
  memcpy(n->hwaddr, mac, 6);
#else
  memcpy(n->hwaddr, snp->Mode->CurrentAddress.Addr, 6);
#endif
  n->flags = NETIF_FLAG_BROADCAST | NETIF_FLAG_ETHARP | NETIF_FLAG_ETHERNET;
#ifdef OPENLEPUS_RESCUE_MDNS
  n->flags |= NETIF_FLAG_IGMP;
#endif
  n->output = etharp_output;
  n->linkoutput = output;
  return ERR_OK;
}
#ifdef OPENLEPUS_RESCUE_DHCP
UINT64 dhcp_seconds(void) { return counter(1); }
UINT64 dhcp_millis(void) { return counter(1000); }
static int link_absent(void) {
  return snp->Mode->MediaPresentSupported && !snp->Mode->MediaPresent;
}
int dhcp_send(const void *data, int size) {
  if (size < 42 || size > 1514 || link_absent() || !frame_ready())
    return -1;
  memcpy(frame, data, size);
  return send_frame(size) == ERR_OK ? 0 : -1;
}
#endif
void run_timeouts(void) {
#ifdef OPENLEPUS_RESCUE_METRICS
  sample_rescue(out);
#endif
  sys_check_timeouts();
}

// The packet remains valid until the next receive. The caller may inspect
// it for DHCP before handing a copy to lwIP.
int receive_packet(void) {
#ifdef OPENLEPUS_UBOOT
  int count = rescue_net_rx(packet, sizeof(packet));
  return count > 0 && (unsigned)count <= sizeof(packet) ? count : 0;
#else
  UINTN size = sizeof(packet);
  EFI_STATUS rx = snp->Receive(snp, NULL, &size, packet, NULL, NULL, NULL);
  if (rx) {
#ifdef OPENLEPUS_RESCUE_DHCP
    return rx == EFI_NOT_READY && !link_absent() ? 0 : -1;
#else
    return 0;
#endif
  }
  return size <= sizeof(packet) ? (int)size : -2;
#endif
}
void wait_packet(void) {
#ifndef OPENLEPUS_UBOOT
  bs->Stall(500);
#endif
}
#ifdef OPENLEPUS_RESCUE_DHCP
void *packet_data(void) { return packet; }
#endif
void deliver_packet(int size) {
  if (size <= 0 || (unsigned)size > sizeof(packet))
    return;
  struct pbuf *p = pbuf_alloc(PBUF_RAW, size, PBUF_RAM);
  if (p &&
      (pbuf_take(p, packet, size) != ERR_OK || lan.input(p, &lan) != ERR_OK))
    pbuf_free(p);
}
static err_t reading(void *a, struct tcp_pcb *c, struct pbuf *p, err_t err) {
  struct connection *slot = a;
  if (!p) {
    slot->ended = 1;
    return ERR_OK;
  }
  if (p->tot_len > sizeof(slot->rx) - slot->received)
    return ERR_MEM;
  slot->received +=
      pbuf_copy_partial(p, slot->rx + slot->received, p->tot_len, 0);
  pbuf_free(p);
  return ERR_OK;
}
static void lost(void *a, err_t err) {
  struct connection *slot = a;
  slot->pcb = NULL;
  slot->ended = 1;
}
static void close_peer(struct tcp_pcb *pcb) {
  if (!pcb)
    return;
  tcp_arg(pcb, NULL);
  tcp_recv(pcb, NULL);
  tcp_err(pcb, NULL);
  if (tcp_close(pcb) != ERR_OK)
    tcp_abort(pcb);
}
static err_t accept_conn(void *a, struct tcp_pcb *c, err_t err) {
  if (!c)
    return ERR_MEM;
  for (unsigned i = 0; i < PEERS; ++i) {
    struct connection *slot = &peers[i];
    // A lost connection still owns a parser until the application sees EOF.
    if (slot->pcb || slot->ended || slot == active)
      continue;
#ifdef OPENLEPUS_RESCUE_TLS
    slot->tls = tls_accept(c);
    if (!slot->tls) {
      tcp_abort(c);
      return ERR_ABRT;
    }
    slot->ready = 0;
#endif
    slot->received = slot->ended = 0;
    slot->accepted = slot->consumed = sys_now();
    slot->upload = 0;
    slot->pcb = c;
    tcp_arg(c, slot);
    tcp_recv(c, reading);
    tcp_err(c, lost);
    return ERR_OK;
  }
  tcp_abort(c);
  return ERR_ABRT;
}
static int open_link(void) {
#ifdef OPENLEPUS_UBOOT
  return rescue_net_open(mac);
#else
  EFI_HANDLE selected = NULL;
  EFI_HANDLE *handles = NULL;
  UINTN count = 0, matches = 0;
  if (bs->LocateHandleBuffer(ByProtocol, &net_id, NULL, &count, &handles))
    return -1;
#if defined(OPENLEPUS_RECOVERY) || defined(OPENLEPUS_RESCUE_DHCP)
  EFI_SIMPLE_NETWORK_PROTOCOL *selected_snp = NULL;
  // Writable and local service profiles require the dedicated adapter.
  // Never select the WAN or LAN based on firmware enumeration order.
  static const UINT8 rescue_mac[] = {0x52, 0x54, 0, 0, 3, 1};
#endif
  for (UINTN i = 0; i < count; ++i) {
    EFI_SIMPLE_NETWORK_PROTOCOL *candidate = NULL;
    if (!bs->HandleProtocol(handles[i], &net_id, (void **)&candidate) &&
        candidate && candidate->Mode
#if defined(OPENLEPUS_RECOVERY) || defined(OPENLEPUS_RESCUE_DHCP)
        && candidate->Mode->HwAddressSize == 6 &&
        !memcmp(candidate->Mode->CurrentAddress.Addr, rescue_mac, 6)
#endif
    ) {
#if defined(OPENLEPUS_RECOVERY) || defined(OPENLEPUS_RESCUE_DHCP)
      // Some firmware publishes one SNP interface on multiple child handles.
      // Count distinct interfaces so aliases do not look like extra adapters.
      if (candidate == selected_snp)
        continue;
      selected_snp = candidate;
#endif
      selected = handles[i];
      ++matches;
#if !defined(OPENLEPUS_RECOVERY) && !defined(OPENLEPUS_RESCUE_DHCP)
      break;
#endif
    }
  }
  bs->FreePool(handles);
  if (matches != 1) {
#if defined(OPENLEPUS_RECOVERY) || defined(OPENLEPUS_RESCUE_DHCP)
    logline(L"SNP adapter selection failed\r\n");
#endif
    return -1;
  }
  // SNP is a single-consumer interface. Disconnect a firmware network stack
  // that could otherwise receive our ARP/TCP frames before the Rescue pump.
  if (bs->OpenProtocol(selected, &net_id, (void **)&snp, application_handle(),
                       NULL, EFI_OPEN_PROTOCOL_EXCLUSIVE))
    return -1;
  if (snp->Mode->State == EfiSimpleNetworkStopped && snp->Start(snp))
    return -1;
  if (snp->Mode->State == EfiSimpleNetworkStarted && snp->Initialize(snp, 0, 0))
    return -1;
  if (snp->Mode->State != EfiSimpleNetworkInitialized)
    return -1;
  // Some firmware exposes an unfiltered SNP with no configurable filters.
  // Keep its defaults; a driver advertising filters must accept both modes.
  UINT32 filters = EFI_SIMPLE_NETWORK_RECEIVE_UNICAST |
                   EFI_SIMPLE_NETWORK_RECEIVE_BROADCAST;
  EFI_MAC_ADDRESS *list = NULL;
  UINTN count_filters = 0;
#ifdef OPENLEPUS_RESCUE_MDNS
  EFI_MAC_ADDRESS multicast = {{1, 0, 0x5e, 0, 0, 0xfb}};
  if (snp->Mode->ReceiveFilterMask & EFI_SIMPLE_NETWORK_RECEIVE_PROMISCUOUS_MULTICAST) {
    filters |= EFI_SIMPLE_NETWORK_RECEIVE_PROMISCUOUS_MULTICAST;
  } else if (snp->Mode->ReceiveFilterMask & EFI_SIMPLE_NETWORK_RECEIVE_MULTICAST) {
    filters |= EFI_SIMPLE_NETWORK_RECEIVE_MULTICAST;
    list = &multicast;
    count_filters = 1;
  }
#endif
  if (snp->Mode->ReceiveFilterMask &&
      ((snp->Mode->ReceiveFilterMask & filters) != filters ||
       snp->ReceiveFilters(snp, filters, 0, FALSE, count_filters, list)))
    return -1;
  logline(L"SNP initialized\r\n");
  return 0;
#endif
}
int listen_port(int port) {
#ifdef OPENLEPUS_RESCUE_TLS
  if (tls_start())
    return -1;
  port = 443;
#endif
  if (open_link())
    return -1;
  lwip_init();
  ip4_addr_t addr, mask, gw;
  IP4_ADDR(&addr, 10, 0, 2, 15);
  IP4_ADDR(&mask, 255, 255, 255, 0);
#ifdef OPENLEPUS_UBOOT
  ip4_addr_set_zero(&gw);
#else
  IP4_ADDR(&gw, 10, 0, 2, 2);
#endif
  if (!netif_add(&lan, &addr, &mask, &gw, NULL, net_init, ethernet_input))
    return -1;
  netif_set_default(&lan);
  netif_set_link_up(&lan);
  netif_set_up(&lan);
  struct tcp_pcb *s = tcp_new();
  if (!s || tcp_bind(s, &addr, port) != ERR_OK)
    return -1;
  s = tcp_listen(s);
  if (!s)
    return -1;
  tcp_accept(s, accept_conn);
  return 0;
}
#ifndef OPENLEPUS_UBOOT
const ip_addr_t *service_address(void) { return netif_ip4_addr(&lan); }
void unavailable(int service) {
  if (service == 1) logline(L"DNS unavailable\r\n");
  if (service == 2) logline(L"DHCP unavailable\r\n");
  if (service == 3) logline(L"UDP probe unavailable\r\n");
  if (service == 4) logline(L"mDNS unavailable\r\n");
}
#endif
void announce_listener(void) {
#ifdef OPENLEPUS_UBOOT
  rescue_log("OpenLepus Rescue: U-Boot + lwIP listening 10.0.2.15:80\n");
#elif defined(OPENLEPUS_RESCUE_TLS)
  logline(L"OpenLepus Rescue: SNP + lwIP listening 10.0.2.15:443\r\n");
#else
  logline(L"OpenLepus Rescue: SNP + lwIP listening 10.0.2.15:80\r\n");
#endif
}
int peer_capacity(void) { return PEERS; }
int receive_capacity(void) { return TCP_WND; }

int begin_poll(void) {
  active = NULL;
#ifdef OPENLEPUS_UBOOT
  if (rescue_poll())
    return -1;
#endif
  return 0;
}
// Snapshot each slot once per pump. No lwIP work runs between this return
// and selection. The caller owns the array and never receives a PCB.
int poll_peers(uint32_t *out, int capacity) {
  if (capacity != 3 * PEERS)
    return -1;
  uint32_t now = sys_now();
  for (unsigned i = 0; i < PEERS; ++i) {
    struct connection *slot = &peers[i];
#ifdef OPENLEPUS_RESCUE_TLS
    if (slot->pcb && !slot->ready) {
      if (slot->received && !tls_feed(slot->tls, slot->rx, slot->received)) {
        tcp_recved(slot->pcb, slot->received);
        slot->received = 0;
      }
      slot->ready = tls_read(slot->tls, slot->plaintext, sizeof(slot->plaintext));
      if (slot->ready < 0)
        slot->ended = 1;
    }
    int readable = slot->ready > 0;
#else
    int readable = slot->received > 0;
#endif
    out[3 * i] = now - slot->accepted;
    out[3 * i + 1] = now - slot->consumed;
    out[3 * i + 2] = !slot->pcb && !slot->ended ? 0 :
        1u | (slot->upload ? 2u : 0u) | (slot->ended || readable ? 4u : 0u);
  }
  return 0;
}

int select_peer(int index, int expired) {
  if (index < 0 || index >= PEERS || active)
    return -1;
  active = &peers[index];
  if (expired)
    active->received = 0;
#ifdef OPENLEPUS_RESCUE_TLS
  if (expired)
    active->ready = 0;
#endif
  used = 0;
  return index;
}

int receive_chunk(unsigned char *dest, int capacity) {
#ifdef OPENLEPUS_RESCUE_TLS
  int n = active->ready;
  if (!active->pcb || n <= 0 || n > capacity)
    return -1;
  memcpy(dest, active->plaintext, n);
  active->ready = 0;
  active->consumed = sys_now();
#else
  if (!active->pcb || !active->received || capacity < 0 ||
      active->received > (unsigned)capacity)
    return -1;
  uint32_t n = active->received;
  memcpy(dest, active->rx, n);
  active->consumed = sys_now();
  active->received = 0;
  // Reopen the receive window only after the request handler consumes the
  // bytes.
  tcp_recved(active->pcb, n);
#endif
  return n;
}
int transmit(void) {
  struct tcp_pcb *peer = active->pcb;
#ifdef OPENLEPUS_RESCUE_TLS
  if (!peer || used > sizeof(tx) || tls_write(active->tls, tx, used))
    return -1;
#else
  if (!peer || used > sizeof(tx) ||
      tcp_write(peer, tx, used, TCP_WRITE_FLAG_COPY) != ERR_OK ||
      tcp_output(peer) != ERR_OK)
    return -1;
#endif
  used = 0;
  return 0;
}
void release_peer(void) {
  if (!active)
    return;
#ifdef OPENLEPUS_RESCUE_TLS
  if (active->pcb)
    tls_shutdown(active->tls);
  tls_free(active->tls);
  active->tls = NULL;
#endif
  close_peer(active->pcb);
  active->pcb = NULL;
  active->ended = 0;
  active = NULL;
}
void emit_bytes(uint8_t *b, int n) {
  if (used > sizeof(tx) || (unsigned)n > sizeof(tx) - used) {
    used = sizeof(tx) + 1;
    return;
  }
  memcpy(tx + used, b, n);
  used += n;
}

// A stream leaves the HTTP request pool after its initial reply. lwIP owns
// copies of the sent bytes. There is only one latest frame for all observers.
enum { OBSERVERS = 2 };
struct observer {
#ifdef OPENLEPUS_RESCUE_TLS
  struct tls_peer *tls;
#endif
  struct tcp_pcb *pcb;
  uint32_t sent;
  int ended, pending;
};
static struct observer observers[OBSERVERS];
static uint8_t latest[96]; // One bounded ASCII event, including the SSE envelope.
static uint32_t latest_len;
static void observer_lost(void *arg, err_t err) {
#ifdef OPENLEPUS_RESCUE_TLS
  struct observer *o = arg;
  tls_free(o->tls);
  o->tls = NULL;
#endif
  ((struct observer *)arg)->pcb = NULL;
}
static err_t observer_recv(void *arg, struct tcp_pcb *c, struct pbuf *p,
                           err_t err) {
  // An event stream has no further request body or pipelined messages.
  if (p)
    pbuf_free(p);
  ((struct observer *)arg)->ended = 1;
  return ERR_OK;
}
int observer_state(int i, uint32_t *state) {
  if ((unsigned)i >= OBSERVERS)
    return -1;
  struct observer *o = &observers[i];
  if (!o->pcb)
    return 0;
  state[0] = o->sent;
  state[1] = o->pending;
  state[2] = o->ended;
  state[3] = tcp_sndbuf(o->pcb) == TCP_SND_BUF;
  return 1;
}
void observer_apply(int i, uint32_t now, int action) {
  struct observer *o = &observers[i];
  if (action < 0) {
#ifdef OPENLEPUS_RESCUE_TLS
    tls_shutdown(o->tls);
    tls_free(o->tls);
    o->tls = NULL;
#endif
    close_peer(o->pcb);
    o->pcb = NULL;
  } else if (action > 0) {
#ifdef OPENLEPUS_RESCUE_TLS
    if (tls_write(o->tls, latest, latest_len)) {
      o->ended = 1;
      return;
    }
#else
    if (tcp_write(o->pcb, latest, latest_len, TCP_WRITE_FLAG_COPY) != ERR_OK)
      return;
#endif
    o->pending = 0;
    o->sent = now;
    tcp_output(o->pcb);
  }
}
void publish_event(const unsigned char *data, int count) {
  if (count <= 0 || (unsigned)count > sizeof(latest))
    return;
  memcpy(latest, data, count);
  latest_len = count;
  for (unsigned i = 0; i < OBSERVERS; ++i)
    if (observers[i].pcb)
      observers[i].pending = 1;
}
int observe_events(uint8_t *header, int count) {
  for (unsigned i = 0; i < OBSERVERS; ++i) {
    struct observer *o = &observers[i];
    if (o->pcb)
      continue;
    emit_bytes(header, count);
    emit_bytes(latest, latest_len);
    if (transmit())
      return 0; // Let the request loop close a failed send.
    o->pcb = active->pcb;
#ifdef OPENLEPUS_RESCUE_TLS
    o->tls = active->tls;
    active->tls = NULL;
#endif
    active->pcb = NULL;
    o->sent = sys_now();
    o->pending = o->ended = 0;
    tcp_arg(o->pcb, o);
    tcp_recv(o->pcb, observer_recv);
    tcp_err(o->pcb, observer_lost);
    return 0;
  }
  return -1;
}
#ifndef OPENLEPUS_UBOOT
void network_init(EFI_SYSTEM_TABLE *st) {
  bs = st->BootServices;
  out = st->ConOut;
  bs->SetWatchdogTimer(0, 0, 0, NULL);
}
#endif
size_t strlen(const char *s) {
  size_t n = 0;
  while (s[n])
    n++;
  return n;
}
int strncmp(const char *a, const char *b, size_t n) {
  for (size_t i = 0; i < n; i++)
    if (!a[i] || a[i] != b[i])
      return (unsigned char)a[i] - (unsigned char)b[i];
  return 0;
}
int atoi(const char *s) {
  int n = 0;
  while (*s >= '0' && *s <= '9' && n < 1000000)
    n = n * 10 + (*s++ - '0');
  return n;
}

#ifdef OPENLEPUS_RECOVERY
void allow_upload(void) { active->upload = 1; }
#endif
