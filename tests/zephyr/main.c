#include <zephyr/kernel.h>
#include <zephyr/net/ethernet.h>
#include <zephyr/net/net_pkt.h>

extern int probe_init(int argc, char **argv);
extern int probe(int seed);
extern int egress(int port, int enabled);
extern void moonbit_allocator_init(void);
static unsigned allocations, releases, live, peak;

void moonbit_runtime_init(int argc, char **argv) { moonbit_allocator_init(); }
_Noreturn void moonbit_panic(void) {
  k_panic();
  CODE_UNREACHABLE;
}

void *probe_alloc(size_t n) {
  size_t *base = k_malloc(n + sizeof(size_t));
  if (!base) {
    moonbit_panic();
  }
  *base = n;
  allocations++;
  live += n;
  peak = MAX(peak, live);
  return base + 1;
}

void probe_free(void *ptr) {
  if (ptr) {
    size_t *base = (size_t *)ptr - 1;
    live -= *base;
    releases++;
    k_free(base);
  }
}

// Intercept driver ingress before local MAC filtering. Transfer ownership
// only when the queue accepts the packet. Never transmit in interrupt context.
K_MSGQ_DEFINE(frames, sizeof(struct net_pkt *), 4, 8);
int __wrap_net_recv_data(struct net_if *iface, struct net_pkt *pkt) {
  net_pkt_set_iface(pkt, iface);
  return k_msgq_put(&frames, &pkt, K_NO_WAIT);
}

int main(void) {
  printk("P0 Zephyr boot\n");
  probe_init(0, NULL);
  unsigned start = live;
  for (int i = 0; i < 10000; i++) {
    int n = 1 + (i & 255);
    int result = probe(i);
    if (result != 2 * i + n + (n == 1) || live != start) {
      printk("FAIL probe %d live=%u\n", i, live);
      return 1;
    }
  }
  if (allocations < 10000 || releases != allocations) {
    printk("FAIL allocation count\n");
    return 1;
  }
  printk("P1 alloc=%u free=%u live=%u peak=%u\n", allocations, releases, live,
         peak);
  const struct device *a = DEVICE_DT_GET(DT_NODELABEL(port_a));
  const struct device *b = DEVICE_DT_GET(DT_NODELABEL(port_b));
  if (!device_is_ready(a) || !device_is_ready(b)) {
    return 1;
  }
  int enabled = 0;
  printk("P2 ready\n");
  while (true) {
    struct net_pkt *pkt;
    k_msgq_get(&frames, &pkt, K_FOREVER);
    const struct device *in = net_if_get_device(net_pkt_iface(pkt));
    int port = egress(in == a ? 1 : in == b ? 2 : 0, enabled);
    if (!port) {
      net_pkt_unref(pkt);
      printk("P2 blocked\n");
      enabled = 1;
      continue;
    }
    const struct device *out = port == 1 ? a : b;
    const struct ethernet_api *api = out->api;
    size_t len = net_pkt_get_len(pkt);
    net_pkt_cursor_init(pkt);
    if (len >= 14 && len <= 1514 && !api->send(out, pkt)) {
      printk("P2 %s %u\n", in == a ? "A>B" : "B>A", (unsigned)len);
    } else {
      printk("FAIL transmit\n");
    }
    net_pkt_unref(pkt);
  }
}
