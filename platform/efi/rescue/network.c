#include <efi.h>
#include <lwip/etharp.h>
#include <lwip/init.h>
#include <lwip/tcp.h>
#include <lwip/timeouts.h>
#include <netif/ethernet.h>
#include <string.h>

static EFI_BOOT_SERVICES *bs;
static EFI_SIMPLE_TEXT_OUT_PROTOCOL *out;
static EFI_SIMPLE_NETWORK_PROTOCOL *snp;
static EFI_GUID net_id = EFI_SIMPLE_NETWORK_PROTOCOL_GUID;
static UINT8 tx[TCP_SND_BUF], frame[2048], packet[2048];
static UINT32 used;
static UINT32 request_limit;
static struct netif lan;
// Queue browser preconnects and asset requests without running two installers.
struct connection {
  struct tcp_pcb *pcb;
  UINT32 received, accepted;
  int ended;
  UINT8 rx[8192];
};
#ifdef OPENLEPUS_RECOVERY
static struct connection peers[4];
#else
static struct connection peers[1];
#endif
static struct connection *active;
static void logline(CHAR16 *s) { out->OutputString(out, s); }
void port_assert(void) {
  logline(L"lwIP assertion\r\n");
  for (;;)
    bs->Stall(100000);
}
u32_t sys_now(void) {
  UINT64 t, f;
  __asm__ volatile("mrs %0, cntvct_el0" : "=r"(t));
  __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(f));
  return t / (f / 1000);
}
static err_t output(struct netif *n, struct pbuf *p) {
  if (p->tot_len > sizeof(frame))
    return ERR_BUF;
  pbuf_copy_partial(p, frame, p->tot_len, 0);
  if (snp->Transmit(snp, 0, p->tot_len, frame, NULL, NULL, NULL))
    return ERR_IF;
  void *done = NULL;
  for (int i = 0; i < 500; i++) {
    if (!snp->GetStatus(snp, NULL, &done) && done == frame)
      return ERR_OK;
    bs->Stall(100);
  }
  logline(L"SNP TX timeout\r\n");
  return ERR_IF;
}
static err_t net_init(struct netif *n) {
  n->name[0] = 'e';
  n->name[1] = '0';
  n->mtu = 1500;
  n->hwaddr_len = 6;
  memcpy(n->hwaddr, snp->Mode->CurrentAddress.Addr, 6);
  n->flags = NETIF_FLAG_BROADCAST | NETIF_FLAG_ETHARP | NETIF_FLAG_ETHERNET;
  n->output = etharp_output;
  n->linkoutput = output;
  return ERR_OK;
}
static void pump(void) {
  sys_check_timeouts();
  UINTN size = sizeof(packet);
  if (snp->Receive(snp, NULL, &size, packet, NULL, NULL, NULL)) {
    bs->Stall(500);
    return;
  }
  if (size > sizeof(packet))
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
  slot->received += pbuf_copy_partial(p, slot->rx + slot->received, p->tot_len, 0);
  pbuf_free(p);
  return ERR_OK;
}
static void lost(void *a, err_t err) {
  struct connection *slot = a;
  slot->pcb = NULL;
  slot->ended = 1;
}
static void disconnect(struct connection *slot) {
  struct tcp_pcb *pcb = slot->pcb;
  if (!pcb)
    return;
  tcp_arg(pcb, NULL);
  tcp_recv(pcb, NULL);
  tcp_err(pcb, NULL);
  if (tcp_close(pcb) != ERR_OK)
    tcp_abort(pcb);
  slot->pcb = NULL;
}
static err_t accept_conn(void *a, struct tcp_pcb *c, err_t err) {
  if (!c)
    return ERR_MEM;
  for (unsigned i = 0; i < sizeof(peers) / sizeof(*peers); ++i) {
    struct connection *slot = &peers[i];
    if (slot->pcb || slot == active)
      continue;
    slot->received = slot->ended = 0;
    slot->accepted = sys_now();
    slot->pcb = c;
    tcp_arg(c, slot);
    tcp_recv(c, reading);
    tcp_err(c, lost);
    return ERR_OK;
  }
  tcp_abort(c);
  return ERR_ABRT;
}
int listen_port(int port) {
#ifdef OPENLEPUS_RECOVERY
  // The writable virt profile has a dedicated, host-loopback-only adapter.
  // Never select the WAN or LAN based on firmware enumeration order.
  static const UINT8 rescue_mac[] = {0x52, 0x54, 0, 0, 3, 1};
  EFI_HANDLE *handles = NULL;
  UINTN count = 0, matches = 0;
  if (bs->LocateHandleBuffer(ByProtocol, &net_id, NULL, &count, &handles))
    return -1;
  for (UINTN i = 0; i < count; ++i) {
    EFI_SIMPLE_NETWORK_PROTOCOL *candidate = NULL;
    if (!bs->HandleProtocol(handles[i], &net_id, (void **)&candidate) &&
        candidate && candidate->Mode && candidate->Mode->HwAddressSize == 6 &&
        !memcmp(candidate->Mode->CurrentAddress.Addr, rescue_mac, 6)) {
      snp = candidate;
      ++matches;
    }
  }
  bs->FreePool(handles);
  if (matches != 1) return -1;
#else
  if (bs->LocateProtocol(&net_id, NULL, (void **)&snp))
    return -1;
#endif
  if (snp->Mode->State == EfiSimpleNetworkStopped && snp->Start(snp))
    return -1;
  if (snp->Mode->State == EfiSimpleNetworkStarted && snp->Initialize(snp, 0, 0))
    return -1;
  if (snp->Mode->State != EfiSimpleNetworkInitialized)
    return -1;
  logline(L"SNP initialized\r\n");
  lwip_init();
  ip4_addr_t addr, mask, gw;
  IP4_ADDR(&addr, 10, 0, 2, 15);
  IP4_ADDR(&mask, 255, 255, 255, 0);
  IP4_ADDR(&gw, 10, 0, 2, 2);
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
  logline(L"OpenLepus Rescue: SNP + lwIP listening 10.0.2.15:80\r\n");
  return 0;
}
int take_peer(void) {
  for (;;) {
    pump();
    for (unsigned i = 0; i < sizeof(peers) / sizeof(*peers); ++i) {
      struct connection *slot = &peers[i];
      if (!slot->pcb)
        continue;
      if (sys_now() - slot->accepted >= (slot->received ? 8000 : 3500) ||
          (slot->ended && !slot->received)) {
        disconnect(slot);
      } else if (slot->received) {
        active = slot;
        used = 0;
        request_limit = 8000;
        return 0;
      }
    }
  }
}
int receive_chunk(unsigned char *dest) {
  UINT32 start = sys_now();
  while (!active->ended && !active->received && sys_now() - start < 3500 &&
         sys_now() - active->accepted < request_limit)
    pump();
  if (!active->pcb || !active->received)
    return -1;
  UINT32 n = active->received;
  memcpy(dest, active->rx, n);
  active->received = 0;
  // Reopen the receive window only after the request handler consumes the bytes.
  tcp_recved(active->pcb, n);
  return n;
}
int transmit(void) {
  struct tcp_pcb *peer = active->pcb;
  if (!peer || used > sizeof(tx) ||
      tcp_write(peer, tx, used, TCP_WRITE_FLAG_COPY) != ERR_OK ||
      tcp_output(peer) != ERR_OK)
    return -1;
  used = 0;
  return 0;
}
void release_peer(void) {
  disconnect(active);
  active = NULL;
}
void emit_bytes(UINT8 *b, int n) {
  if (used > sizeof(tx) || (unsigned)n > sizeof(tx) - used) {
    used = sizeof(tx) + 1;
    return;
  }
  memcpy(tx + used, b, n);
  used += n;
}
void network_init(EFI_SYSTEM_TABLE *st) {
  bs = st->BootServices;
  out = st->ConOut;
  bs->SetWatchdogTimer(0, 0, 0, NULL);
}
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
void allow_upload(void) { request_limit = 120000; }
void drain_network(void) {
  UINT32 start = sys_now();
  while (sys_now() - start < 750)
    pump();
}
#endif
