#include <strings.h>
#include <zephyr/net/socket.h>
// Zephyr terminates TCP. MoonBit admits management traffic and
// selects the address and VLAN. Keep recovery on the independent sixth NIC.
#include <zephyr/kernel.h>
#include <zephyr/net/dummy.h>
#include <zephyr/net/ethernet.h>

static unsigned allowed[4][2];
extern int __real_net_recv_data(struct net_if *, struct net_pkt *);
extern struct k_mutex switch_lock;
static struct net_if *lan;
static uint8_t mac[] = {2, 0, 0, 0, 7, 1};
static struct in_addr addresses[4];
static struct in_addr mask = {.s4_addr = {255, 255, 255, 0}};
static int vlans[4];
static struct {
  const struct device *dev;
  int port;
  bool tagged;
  uint8_t vlan[4];
  uint8_t mac[6];
} peers[4][256];

static void init(struct net_if *iface) {
  lan = iface;
  net_if_set_link_addr(iface, mac, sizeof(mac), NET_LINK_ETHERNET);
}

static int transmit(const struct device *dev, const uint8_t *data, size_t len) {
  struct net_if *iface = net_if_lookup_by_dev(dev);
  struct net_pkt *pkt =
      net_pkt_alloc_with_buffer(iface, len, AF_UNSPEC, 0, K_NO_WAIT);
  if (!pkt)
    return -ENOMEM;
  int rc = net_pkt_write(pkt, data, len);
  if (!rc) {
    net_pkt_cursor_init(pkt);
    const struct ethernet_api *api = dev->api;
    rc = api->send(dev, pkt);
  }
  net_pkt_unref(pkt);
  return rc;
}

static int output(const struct device *dev, struct net_pkt *pkt) {
  static uint8_t frame[1518];
  size_t len = net_pkt_get_len(pkt);
  if (len < 40 || len > 1500)
    return -EINVAL;
  if (k_mutex_lock(&switch_lock, K_MSEC(50)))
    return -EAGAIN;
  int rc = -EHOSTUNREACH;
  net_pkt_cursor_init(pkt);
  if (!net_pkt_read(pkt, frame + 14, len)) {
    unsigned host = frame[33];
    for (int i = 0; i < 4; i++) {
      const struct in_addr *address = &addresses[i];
      bool tag = peers[i][host].tagged;
      int port = peers[i][host].port;
      if (!peers[i][host].dev || frame[23] != 6 ||
          memcmp(frame + 26, address, 4) || memcmp(frame + 30, address, 3) ||
          port < 1 || port > 5 || !(allowed[i][!!tag] & (1u << port)))
        continue;
      memcpy(frame, peers[i][host].mac, 6);
      memcpy(frame + 6, mac, 6);
      frame[12] = 8;
      frame[13] = 0;
      if (len < 46)
        memset(frame + 14 + len, 0, 46 - len);
      len = MAX(60, 14 + len);
      if (tag) {
        memmove(frame + 16, frame + 12, len - 12);
        memcpy(frame + 12, peers[i][host].vlan, 4);
        len += 4;
      }
      rc = transmit(peers[i][host].dev, frame, len);
      break;
    }
  }
  k_mutex_unlock(&switch_lock);
  return rc;
}
static const struct dummy_api api = {.iface_api.init = init, .send = output};
NET_DEVICE_INIT(lan_device, "switch_lan", NULL, NULL, NULL, NULL,
                CONFIG_KERNEL_INIT_PRIORITY_DEFAULT, &api, DUMMY_L2,
                NET_L2_GET_CTX_TYPE(DUMMY_L2), 1500);

int lan_matches(int i, int ip, int vlan) {
  return i >= 0 && i < 4 && ntohl(addresses[i].s_addr) == (uint32_t)ip &&
         vlans[i] == vlan;
}

int64_t lan_send(const uint8_t *data, int len) {
  const struct device *uplink = DEVICE_DT_GET(DT_NODELABEL(port_a));
  if (len <= 0 || len > 1518 || transmit(uplink, data, len))
    return -1;
  return k_uptime_get();
}

// The switch lock covers the entire refresh, including peer invalidation.
void lan_update(int i, uint32_t address, int vlan, unsigned access, unsigned tagged) {
  if (i < 0 || i >= 4)
    return;
  allowed[i][0] = access;
  allowed[i][1] = tagged;
  uint32_t ip = htonl(address);
  struct in_addr *addr = &addresses[i];
  if (vlans[i] == vlan && addr->s_addr == ip)
    return;
  memset(peers[i], 0, sizeof(peers[i]));
  vlans[i] = vlan;
  if (addr->s_addr == ip)
    return;
  if (addr->s_addr)
    net_if_ipv4_addr_rm(lan, addr);
  addr->s_addr = ip;
  if (ip && (!net_if_ipv4_addr_add(lan, addr, NET_ADDR_MANUAL, 0) ||
             !net_if_ipv4_set_netmask_by_addr(lan, addr, &mask))) {
    printk("FAIL LAN address\n");
    addr->s_addr = 0;
  }
}

void lan_ingress(int slot, const struct device *dev, int port,
                 const uint8_t *frame, size_t len, int hdr, int host) {
  if ((hdr != 14 && hdr != 18) || len < (size_t)hdr || (unsigned)host >= 256)
    return;
  struct net_pkt *pkt =
      net_pkt_rx_alloc_with_buffer(lan, len - hdr, AF_UNSPEC, 0, K_NO_WAIT);
  if (!pkt)
    return;
  peers[slot][host].dev = dev;
  peers[slot][host].port = port;
  peers[slot][host].tagged = hdr == 18;
  if (hdr == 18)
    memcpy(peers[slot][host].vlan, frame + 12, 4);
  memcpy(peers[slot][host].mac, frame + 6, 6);
  if (net_pkt_write(pkt, frame + hdr, len - hdr)) {
    net_pkt_unref(pkt);
    return;
  }
  net_pkt_cursor_init(pkt);
  if (__real_net_recv_data(lan, pkt) < 0)
    net_pkt_unref(pkt);
}
