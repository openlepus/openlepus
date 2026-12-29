// APSTA only. Both hooks run synchronously on the lwIP thread.
// No frame or interface pointer survives a call.
#include "forward.h"
#include "lwip/ip.h"
#include "lwip/netif.h"
#include "lwip/prot/udp.h"

static const char peer[] =
#include "peer.inc"
    ;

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

// After reverse translation, narrow lwIP forwarding to one on-link echo
// peer. A negative result still runs the standard broadcast/routing checks.
int trial_forward(struct pbuf *p) {
  const struct ip_hdr *ip = p->payload;
  struct netif *in = netif_get_by_index(p->if_idx);
  struct netif *wan = netif_default;
  ip4_addr_t target;
  if (!in || !wan || wan->napt || !netif_is_up(wan) || !netif_is_link_up(wan) ||
      ip4_addr_isany(netif_ip4_addr(wan)) || !ip4addr_aton(peer, &target) ||
      !ip4_addr_netcmp(&target, netif_ip4_addr(wan), netif_ip4_netmask(wan)) ||
      ip4_addr_isbroadcast(&target, wan) || ip4_addr_ismulticast(&target) ||
      IPH_PROTO(ip) != IP_PROTO_UDP || IPH_HL_BYTES(ip) != IP_HLEN ||
      (IPH_OFFSET(ip) & lwip_htons(IP_MF | IP_OFFMASK)) ||
      p->len < IP_HLEN + UDP_HLEN)
    return 0;
  const struct udp_hdr *udp = (const void *)((const u8_t *)ip + IP_HLEN);
  if (in->napt && client(lwip_ntohl(ip->src.addr)) &&
      ip->dest.addr == target.addr && udp->dest == lwip_htons(19081))
    return -1;
  if (in == wan && ip->src.addr == target.addr &&
      udp->src == lwip_htons(19081) && client(lwip_ntohl(ip->dest.addr)))
    return -1;
  return 0;
}
