#include <strings.h>
#include <zephyr/net/socket.h>
// Zephyr terminates TCP. MoonBit admits management traffic and
// selects the address and VLAN. Keep recovery on the independent sixth NIC.
#include <zephyr/kernel.h>
#include <zephyr/net/dummy.h>
#include <zephyr/net/ethernet.h>

extern int lan_address(int slot);
extern int lan_vlan(int slot);
extern int lan_allowed(int slot, int port, int tagged);
extern int lan_name(int slot, int index);
extern int client_poll(int64_t now);
extern void client_sent(int64_t now);
extern int __real_net_recv_data(struct net_if *, struct net_pkt *);
extern struct k_mutex switch_lock;
static struct net_if *lan;
static uint8_t mac[] = {2, 0, 0, 0, 7, 1};
static struct in_addr addresses[4];
static struct in_addr mask = {.s4_addr = {255, 255, 255, 0}};
static int vlans[4];
static struct {
  const struct device *dev;
  int port, tag;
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
      int tag = peers[i][host].tag;
      int port = peers[i][host].port;
      if (!peers[i][host].dev || frame[23] != 6 ||
          memcmp(frame + 26, address, 4) || memcmp(frame + 30, address, 3) ||
          vlans[i] != lan_vlan(i) ||
          ntohl(address->s_addr) != (uint32_t)lan_address(i) ||
          !lan_allowed(i, port, tag))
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
        frame[12] = 0x81;
        frame[13] = 0;
        frame[14] = tag >> 8;
        frame[15] = tag;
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

extern int awaiting_client(int slot);
int lan_ready(int i) {
  return !awaiting_client(i) &&
         ntohl(addresses[i].s_addr) == (uint32_t)lan_address(i) &&
         vlans[i] == lan_vlan(i);
}

void lan_sync(void);
void lan_poll(const struct device *uplink, uint8_t *out) {
  int len = client_poll(k_uptime_get());
  if (len && !transmit(uplink, out, len))
    client_sent(k_uptime_get());
  lan_sync();
}

// Refresh under switch_lock before exposing the new scope to TCP.
void lan_sync(void) {
  for (int i = 0; i < 4; i++) {
    uint32_t ip = htonl((uint32_t)lan_address(i));
    struct in_addr *addr = &addresses[i];
    if (vlans[i] == lan_vlan(i) && addr->s_addr == ip)
      continue;
    memset(peers[i], 0, sizeof(peers[i]));
    vlans[i] = lan_vlan(i);
    if (addr->s_addr == ip)
      continue;
    if (addr->s_addr)
      net_if_ipv4_addr_rm(lan, addr);
    addr->s_addr = ip;
    if (ip && (!net_if_ipv4_addr_add(lan, addr, NET_ADDR_MANUAL, 0) ||
               !net_if_ipv4_set_netmask_by_addr(lan, addr, &mask))) {
      printk("FAIL LAN address\n");
      addr->s_addr = 0;
    }
  }
}

void lan_ingress(int slot, const struct device *dev, int port,
                 const uint8_t *frame, size_t len) {
  int tag = frame[12] == 0x81 ? (frame[14] << 8) | frame[15] : 0;
  int hdr = tag ? 18 : 14;
  unsigned host = frame[hdr + 15];
  struct net_pkt *pkt =
      net_pkt_rx_alloc_with_buffer(lan, len - hdr, AF_UNSPEC, 0, K_NO_WAIT);
  if (!pkt)
    return;
  peers[slot][host].dev = dev;
  peers[slot][host].port = port;
  peers[slot][host].tag = tag;
  memcpy(peers[slot][host].mac, frame + 6, 6);
  if (net_pkt_write(pkt, frame + hdr, len - hdr)) {
    net_pkt_unref(pkt);
    return;
  }
  net_pkt_cursor_init(pkt);
  if (__real_net_recv_data(lan, pkt) < 0)
    net_pkt_unref(pkt);
}

// Check the HTTP Host against the receiving address, never another VLAN.
bool lan_host(int fd, const char *host) {
  struct sockaddr_in local;
  socklen_t n = sizeof(local);
  if (zsock_getsockname(fd, (struct sockaddr *)&local, &n))
    return false;
  if (local.sin_addr.s_addr == htonl(0x0a00020f))
    return !strncmp(host, "127.0.0.1:", 10);
  bool ok = false;
  k_mutex_lock(&switch_lock, K_FOREVER);
  for (int i = 0; i < 4; i++) {
    if (!lan_address(i) || addresses[i].s_addr != local.sin_addr.s_addr ||
        !lan_ready(i))
      continue;
    char ip[16], name[16] = {0};
    net_addr_ntop(AF_INET, &addresses[i], ip, sizeof(ip));
    for (int j = 0; j < 10; j++)
      name[j] = lan_name(i, j);
    strcat(name, ".test");
    ok = !strcmp(ip, host) || !strncasecmp(name, host, sizeof(name));
  }
  k_mutex_unlock(&switch_lock);
  return ok;
}
