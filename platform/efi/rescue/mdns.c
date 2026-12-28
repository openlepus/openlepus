// The pump drains one datagram after each Ethernet frame. Never retain a
// borrowed pbuf across a callback or let native code call MoonBit.
#include "service.h"
#include <lwip/igmp.h>
#include <lwip/ip.h>
#include <lwip/udp.h>

static struct udp_pcb *listener;
static ip_addr_t group, sender;
static u16_t sender_port;
static UINT8 datagram[1472];
static int received, metadata;

static void receive_mdns(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                         const ip_addr_t *address, u16_t port) {
  const ip_addr_t *dst = ip_current_dest_addr();
  const struct netif *net = ip_current_netif();
  UINT16 n = p->tot_len;
  if (!received && n && n <= sizeof(datagram) &&
      pbuf_copy_partial(p, datagram, n, 0) == n) {
    metadata = !!ip_addr_eq(dst, &group) |
               (!!ip_addr_eq(dst, service_address()) << 1) |
               (!!ip4_addr_net_eq(address, service_address(), netif_ip4_netmask(net)) << 2) |
               (!!ip_addr_isbroadcast(address, net) << 3) |
               (!!ip_addr_eq(address, service_address()) << 4);
    sender = *address;
    sender_port = port;
    received = n;
  }
  pbuf_free(p);
}

int mdns_open(void) {
  IP4_ADDR(&group, 224, 0, 0, 251);
  listener = udp_new();
  if (!listener)
    return -1;
  if (udp_bind(listener, IP_ADDR_ANY, 5353) != ERR_OK ||
      igmp_joingroup(service_address(), &group) != ERR_OK) {
    udp_remove(listener);
    listener = NULL;
    return -1;
  }
  listener->ttl = 255;
  udp_set_multicast_ttl(listener, 255);
  udp_recv(listener, receive_mdns, NULL);
  return 0;
}

void mdns_close(void) {
  if (listener) {
    udp_remove(listener);
    listener = NULL;
    igmp_leavegroup(service_address(), &group);
  }
  received = 0;
}

int mdns_take(int *info) {
  info[0] = sender_port;
  info[1] = metadata;
  int n = received;
  received = 0;
  return n;
}
void *mdns_data(void) { return datagram; }

void mdns_send(const void *data, int n, int multicast) {
  if (!listener || n <= 0 || n > 512)
    return;
  struct pbuf *buf = pbuf_alloc(PBUF_TRANSPORT, n, PBUF_RAM);
  if (!buf)
    return;
  if (pbuf_take(buf, data, n) == ERR_OK)
    udp_sendto(listener, buf, multicast ? &group : &sender,
               multicast ? 5353 : sender_port);
  pbuf_free(buf);
}
