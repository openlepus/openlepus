// APSTA only. Both hooks run synchronously on the lwIP thread.
// No frame or interface pointer survives a call.
#include "forward.h"
#include "lwip/ip.h"
#include "lwip/netif.h"
#include "lwip/prot/udp.h"

#ifdef INTERNET_TRIAL
#include "lwip/prot/tcp.h"

// Reject non-public destinations and every on-link station address.
static int outside(const struct netif *wan, u32_t ip) {
  ip4_addr_t addr = {.addr = ip};
  u32_t a = lwip_ntohl(ip);
  return !ip4_addr_netcmp(&addr, netif_ip4_addr(wan), netif_ip4_netmask(wan)) &&
         (a >> 24) != 0 && (a >> 24) != 10 && (a >> 24) != 127 &&
         (a >> 22) != 0x191 && (a >> 16) != 0xa9fe && (a >> 20) != 0xac1 &&
         (a >> 16) != 0xc0a8 && (a >> 8) != 0xc00000 && (a >> 8) != 0xc00002 &&
         (a >> 8) != 0xc05863 && (a >> 17) != 0x6309 && (a >> 8) != 0xc63364 &&
         (a >> 8) != 0xcb0071 && a < 0xe0000000U;
}
#else
static const char peer[] =
#include "peer.inc"
    ;

#endif

static int client(u32_t ip) { return ip >= 0xc0000264U && ip <= 0xc0000267U; }

// Before destination translation, reject direct uplink routes to the AP
// subnet. The hook owns the pbuf only when it consumes the packet.
int trial_ingress(struct pbuf *p, struct netif *in) {
  if (p->len < IP_HLEN)
    return 0;
  const struct ip_hdr *ip = p->payload;
  u32_t dst = lwip_ntohl(ip->dest.addr);
  if ((!in->napt && (dst >> 8) == 0xc00002U) ||
      (in->napt && (IPH_OFFSET(ip) & lwip_htons(IP_MF | IP_OFFMASK)))) {
    pbuf_free(p);
    return 1;
  }
  return 0;
}

// After reverse translation, narrow lwIP forwarding to the selected trial.
// A negative result still runs the standard broadcast/routing checks.
int trial_forward(struct pbuf *p) {
  const struct ip_hdr *ip = p->payload;
  struct netif *in = netif_get_by_index(p->if_idx);
  struct netif *wan = netif_default;
  if (!in || !wan || wan->napt || !netif_is_up(wan) || !netif_is_link_up(wan) ||
      ip4_addr_isany(netif_ip4_addr(wan)) || IPH_HL_BYTES(ip) != IP_HLEN ||
      (IPH_OFFSET(ip) & lwip_htons(IP_MF | IP_OFFMASK)))
    return 0;
#ifdef INTERNET_TRIAL
  // Block forwarding on the lwIP thread even before the pump sees a new lease.
  if (((lwip_ntohl(netif_ip4_addr(wan)->addr) ^ 0xc0000200U) &
       lwip_ntohl(netif_ip4_netmask(wan)->addr) & 0xffffff00U) == 0)
    return 0;
  if (!((IPH_PROTO(ip) == IP_PROTO_TCP && p->len >= IP_HLEN + TCP_HLEN) ||
        (IPH_PROTO(ip) == IP_PROTO_UDP && p->len >= IP_HLEN + UDP_HLEN)))
    return 0;
  if (in->napt && client(lwip_ntohl(ip->src.addr)) &&
      outside(wan, ip->dest.addr))
    return -1;
  if (in == wan && outside(wan, ip->src.addr) &&
      client(lwip_ntohl(ip->dest.addr)))
    return -1;
  return 0;
#else
  ip4_addr_t target;
  if (!ip4addr_aton(peer, &target) ||
      !ip4_addr_netcmp(&target, netif_ip4_addr(wan), netif_ip4_netmask(wan)) ||
      ip4_addr_isbroadcast(&target, wan) || ip4_addr_ismulticast(&target) ||
      IPH_PROTO(ip) != IP_PROTO_UDP || p->len < IP_HLEN + UDP_HLEN)
    return 0;
  const struct udp_hdr *udp = (const void *)((const u8_t *)ip + IP_HLEN);
  if (in->napt && client(lwip_ntohl(ip->src.addr)) &&
      ip->dest.addr == target.addr && udp->dest == lwip_htons(19081))
    return -1;
  if (in == wan && ip->src.addr == target.addr &&
      udp->src == lwip_htons(19081) && client(lwip_ntohl(ip->dest.addr)))
    return -1;
  return 0;
#endif
}
