// Disposable QEMU links. A length-prefixed TCP record contains a link byte and
// one IP packet. A single loopback-forwarded lab peer owns both endpoints. No
// host netif.
#include "esp_heap_caps.h"
#include "lwip/ip4.h"
#include "lwip/lwip_napt.h"
#include "lwip/sockets.h"
#include "lwip/tcpip.h"
#include <stdio.h>
#include <string.h>
extern void link_bytes(int link, int outgoing, unsigned size);
static uint8_t wire[1501];
#ifdef LAB_ROUTER
static struct netif lan, wan;
static int captured, side;

static err_t capture(struct netif *n, struct pbuf *p, const ip4_addr_t *dest) {
  if (!side || p->tot_len > 1500 || captured)
    return ERR_IF;
  wire[0] = (n == &lan) ? 1 : 2;
  captured = pbuf_copy_partial(p, wire + 1, p->tot_len, 0) + 1;
  return ERR_OK;
}
static err_t link_init(struct netif *n) {
  n->name[0] = 'v';
  n->name[1] = (n == &lan) ? 'l' : 'w';
  n->mtu = 1500;
  n->output = capture;
  n->flags = NETIF_FLAG_LINK_UP;
  return ERR_OK;
}
static void add_links(void *unused) {
  ip4_addr_t ip, mask, zero = {0};
  IP4_ADDR(&ip, 192, 0, 2, 1);
  IP4_ADDR(&mask, 255, 255, 255, 0);
  if (!netif_add(&lan, &ip, &mask, &zero, NULL, link_init, tcpip_input) ||
      !netif_add(&wan, &zero, &mask, &zero, NULL, link_init, tcpip_input))
    abort();
  netif_set_up(&lan);
}
static void set_wan(void *arg) {
  uint32_t address = *(uint32_t *)arg;
  ip4_addr_t ip = {.addr = htonl(address)};
  if (!address) {
    ip_napt_enable_netif(&lan, 0);
    netif_set_down(&wan);
  }
  netif_set_ipaddr(&wan, &ip);
  if (address) {
    netif_set_up(&wan);
    if (!ip_napt_enable_netif(&lan, 1))
      abort();
  }
}
int32_t configure_wan(uint32_t address) {
  int ok = tcpip_callback_wait(set_wan, &address) == ERR_OK;
  printf("WAN %08lx applied=%d free=%u\n", (unsigned long)address, ok,
         (unsigned)heap_caps_get_free_size(MALLOC_CAP_8BIT));
  return ok;
}
#else
int32_t configure_wan(uint32_t address) { return 0; }
#endif
static int fd = -1;
void links_start(void) {
#ifdef LAB_ROUTER
  if (tcpip_callback_wait(add_links, NULL) != ERR_OK)
    abort();
#endif
  fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(9070)};
  a.sin_addr.s_addr = inet_addr("10.0.2.15");
  if (fd < 0 || bind(fd, (struct sockaddr *)&a, sizeof(a)) || listen(fd, 1) ||
      fcntl(fd, F_SETFL, O_NONBLOCK) < 0)
    abort();
}
static int peer = -1;
static int used;
static uint8_t prefix[2];
static void disconnect_peer(void) {
  close(peer);
  peer = -1;
  used = 0;
}
int32_t receive_frame(uint8_t *dst) {
  if (peer < 0) {
    peer = accept(fd, NULL, NULL);
    if (peer < 0)
      return 0;
    int on = 1;
    setsockopt(peer, IPPROTO_TCP, TCP_NODELAY, &on, sizeof(on));
  }
  int need = used < 2 ? 2 : (2 + prefix[0] * 256 + prefix[1]);
  if (need > 1503 || need <= used) {
    disconnect_peer();
    return 0;
  }
  int n = recv(peer, used < 2 ? prefix + used : dst + used - 2, need - used,
               MSG_DONTWAIT);
  if (n < 0 && errno == EWOULDBLOCK)
    return 0;
  if (n <= 0) {
    disconnect_peer();
    return 0;
  }
  used += n;
  if (used != need || used == 2)
    return 0;
  used = 0;
  if (need > 3 && dst[0])
    link_bytes(dst[0], 0, need - 3);
  return need - 2;
}
static int transmit(int n) {
  if (peer < 0)
    return 0;
  uint16_t size = htons(n);
  if (send(peer, &size, 2, MSG_DONTWAIT) != 2 ||
      send(peer, wire, n, MSG_DONTWAIT) != n) {
    disconnect_peer();
    return 0;
  }
  link_bytes(wire[0], 1, n - 1);
  return 1;
}
int32_t send_frame(int32_t link, const uint8_t *data, int32_t n) {
  if (n < 1 || n > 1500)
    return 0;
  wire[0] = link;
  memcpy(wire + 1, data, n);
  return transmit(n + 1);
}
#ifdef LAB_ROUTER
struct injection {
  int port;
  struct pbuf *p;
};
static void inject(void *arg) {
  struct injection *in = arg;
  captured = 0;
  side = in->port;
  ip4_input(in->p, side == 1 ? &lan : &wan);
  side = 0;
}
void forward_frame(int32_t link, const uint8_t *data, int32_t n) {
  if (n < 28 || n > 1500)
    return;
  struct injection in = {link, pbuf_alloc(PBUF_RAW, n, PBUF_RAM)};
  if (!in.p)
    return;
  if (pbuf_take(in.p, data, n) != ERR_OK ||
      tcpip_callback_wait(inject, &in) != ERR_OK) {
    pbuf_free(in.p);
    return;
  }
  if (captured)
    transmit(captured);
}
#else
void forward_frame(int32_t link, const uint8_t *data, int32_t n) {}
#endif
#include "esp_random.h"
#include "moonbit.h"
int32_t moonbit_rt_get_random(moonbit_bytes_t bytes) {
  esp_fill_random(bytes, Moonbit_array_length(bytes));
  return 0;
}
