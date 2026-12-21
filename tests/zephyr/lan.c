#include <strings.h>
// Zephyr terminates TCP. MoonBit admits untagged management traffic and
// selects the address and VLAN. Keep recovery on the independent sixth NIC.
#include <zephyr/kernel.h>
#include <zephyr/net/dummy.h>
#include <zephyr/net/ethernet.h>

extern int lan_address(void);
extern int lan_vlan(void);
extern int lan_allowed(int port);
extern int lan_name(int index);
extern int client_poll(int64_t now);
extern void client_sent(int64_t now);
extern int __real_net_recv_data(struct net_if *, struct net_pkt *);
extern struct k_mutex switch_lock;
static struct net_if *lan;
static uint8_t mac[] = {2, 0, 0, 0, 7, 1};
static struct in_addr address = {.s4_addr = {192, 0, 2, 0}};
static struct in_addr mask = {.s4_addr = {255, 255, 255, 0}};
static int vlan;
static struct {
  const struct device *dev;
  int port;
  uint8_t mac[6];
} peers[256];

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
  static uint8_t frame[1514];
  size_t len = net_pkt_get_len(pkt);
  if (len < 40 || len > 1500)
    return -EINVAL;
  if (k_mutex_lock(&switch_lock, K_MSEC(50)))
    return -EAGAIN;
  int rc = -EHOSTUNREACH;
  net_pkt_cursor_init(pkt);
  if (!net_pkt_read(pkt, frame + 14, len)) {
    unsigned host = frame[33];
    if (peers[host].dev && frame[23] == 6 && !memcmp(frame + 26, &address, 4) &&
        !memcmp(frame + 30, &address, 3) && vlan == lan_vlan() &&
        lan_address() == frame[29] && lan_allowed(peers[host].port)) {
      memcpy(frame, peers[host].mac, 6);
      memcpy(frame + 6, mac, 6);
      frame[12] = 8;
      frame[13] = 0;
      if (len < 46)
        memset(frame + 14 + len, 0, 46 - len);
      rc = transmit(peers[host].dev, frame, MAX(60, 14 + len));
    }
  }
  k_mutex_unlock(&switch_lock);
  return rc;
}
static const struct dummy_api api = {.iface_api.init = init, .send = output};
NET_DEVICE_INIT(lan_device, "switch_lan", NULL, NULL, NULL, NULL,
                CONFIG_KERNEL_INIT_PRIORITY_DEFAULT, &api, DUMMY_L2,
                NET_L2_GET_CTX_TYPE(DUMMY_L2), 1500);

int lan_ready(void) {
  return address.s4_addr[3] == lan_address() && vlan == lan_vlan();
}

void lan_poll(const struct device *uplink, uint8_t *out) {
  int len = client_poll(k_uptime_get());
  if (len && !transmit(uplink, out, len))
    client_sent(k_uptime_get());
  int host = lan_address();
  if (vlan != lan_vlan() || host != address.s4_addr[3]) {
    memset(peers, 0, sizeof(peers));
    vlan = lan_vlan();
    if (host == address.s4_addr[3])
      return;
    if (address.s4_addr[3])
      net_if_ipv4_addr_rm(lan, &address);
    address.s4_addr[3] = host;
    if (host && (!net_if_ipv4_addr_add(lan, &address, NET_ADDR_MANUAL, 0) ||
                 !net_if_ipv4_set_netmask_by_addr(lan, &address, &mask))) {
      printk("FAIL LAN address\n");
      address.s4_addr[3] = 0;
    }
  }
}

void lan_ingress(const struct device *dev, int port, const uint8_t *frame,
                 size_t len) {
  unsigned host = frame[29];
  struct net_pkt *pkt =
      net_pkt_rx_alloc_with_buffer(lan, len - 14, AF_UNSPEC, 0, K_NO_WAIT);
  if (!pkt)
    return;
  peers[host].dev = dev;
  peers[host].port = port;
  memcpy(peers[host].mac, frame + 6, 6);
  if (net_pkt_write(pkt, frame + 14, len - 14)) {
    net_pkt_unref(pkt);
    return;
  }
  net_pkt_cursor_init(pkt);
  if (__real_net_recv_data(lan, pkt) < 0)
    net_pkt_unref(pkt);
}

bool lan_host(const char *host) {
  char ip[16], name[16] = {0};
  k_mutex_lock(&switch_lock, K_FOREVER);
  int active = lan_address();
  snprintk(ip, sizeof(ip), "192.0.2.%d", active);
  for (int i = 0; i < 10; i++)
    name[i] = lan_name(i);
  strcat(name, ".test");
  k_mutex_unlock(&switch_lock);
  return active &&
         (!strcmp(ip, host) || !strncasecmp(name, host, sizeof(name)));
}
