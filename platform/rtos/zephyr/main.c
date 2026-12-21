#include <moonbit.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/kernel.h>
#include <zephyr/net/ethernet.h>
#include <zephyr/net/net_pkt.h>
#include <zephyr/random/random.h>

extern int probe_init(int argc, char **argv);
extern int probe(int seed);
extern int egress(int port, int length, int64_t now);
extern int profile(int command);
extern uint8_t *frame_buffer(int output);
extern int emit_frame(int port);
extern int64_t count(int port, int tx);
extern void moonbit_allocator_init(void);
static unsigned allocations, releases, live, peak;

void moonbit_runtime_init(int argc, char **argv) { moonbit_allocator_init(); }

// MoonBit seeds its hash tables here. QEMU uses Zephyr test randomness.
int32_t moonbit_rt_get_random(moonbit_bytes_t bytes) {
  return sys_csrand_get(bytes, Moonbit_array_length(bytes));
}

// The freestanding runtime has no stderr for MoonBit diagnostics.
void moonbit_eprintln(moonbit_string_t message) {
  for (unsigned i = 0; i < Moonbit_array_length(message); ++i)
    printk("%c", message[i] < 128 ? message[i] : 63);
  printk("\n");
}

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
K_MUTEX_DEFINE(switch_lock);
extern int management_start(void);
extern void flash_start(void);
extern void lan_poll(const struct device *, uint8_t *);
extern void lan_ingress(int, const struct device *, int, const uint8_t *,
                        size_t);
extern void interrupt_flash_once(void);
extern void expire(int64_t now);
extern int __real_net_recv_data(struct net_if *, struct net_pkt *);
K_MSGQ_DEFINE(frames, sizeof(struct net_pkt *), 4, 8);
int __wrap_net_recv_data(struct net_if *iface, struct net_pkt *pkt) {
  if (net_if_get_device(iface) == DEVICE_DT_GET(DT_NODELABEL(management)))
    return __real_net_recv_data(iface, pkt);
  net_pkt_set_iface(pkt, iface);
  return k_msgq_put(&frames, &pkt, K_NO_WAIT);
}

int main(void) {
  printk("P0 Zephyr boot\n");
  probe_init(0, NULL);
  unsigned start = live;
  unsigned initial_alloc = allocations, initial_free = releases;
  for (int i = 0; i < 10000; i++) {
    int n = 1 + (i & 255);
    int result = probe(i);
    if (result != 2 * i + n + (n == 1) || live != start) {
      printk("FAIL probe %d live=%u\n", i, live);
      return 1;
    }
  }
  if (allocations - initial_alloc != 10000 ||
      releases - initial_free != 10000) {
    printk("FAIL allocation count\n");
    return 1;
  }
  printk("P1 alloc=%u free=%u live=%u peak=%u\n", allocations - initial_alloc,
         releases - initial_free, live, peak);
  const struct device *ports[] = {
      DEVICE_DT_GET(DT_NODELABEL(port_a)), DEVICE_DT_GET(DT_NODELABEL(port_b)),
      DEVICE_DT_GET(DT_NODELABEL(port_c)), DEVICE_DT_GET(DT_NODELABEL(port_d)),
      DEVICE_DT_GET(DT_NODELABEL(port_e))};
  for (int i = 0; i < 5; ++i)
    if (!device_is_ready(ports[i]))
      return 1;

  uint8_t *input = frame_buffer(0), *output = frame_buffer(1);
  const struct device *uart = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));
  flash_start();
  if (management_start()) {
    printk("FAIL management\n");
    return 1;
  }
  printk("P3 ready\n");
  while (true) {
    k_mutex_lock(&switch_lock, K_FOREVER);
    expire(k_uptime_get());
    lan_poll(ports[0], output);
    k_mutex_unlock(&switch_lock);
    unsigned char command;
    if (!uart_poll_in(uart, &command)) {
      k_mutex_lock(&switch_lock, K_FOREVER);
      if (command == 'F') {
        interrupt_flash_once();
        k_mutex_unlock(&switch_lock);
        printk("P6 interrupt armed\n");
        continue;
      }
      if (!profile(command)) {
        k_mutex_unlock(&switch_lock);
        printk("FAIL profile\n");
        return 1;
      }
      k_mutex_unlock(&switch_lock);
      printk("P4 profile=%c\n", command);
    }
    struct net_pkt *pkt;
    if (k_msgq_get(&frames, &pkt, K_MSEC(10)))
      continue;
    const struct device *in = net_if_get_device(net_pkt_iface(pkt));
    int port = 0;
    for (int i = 0; i < 5; ++i)
      if (ports[i] == in)
        port = i + 1;
    size_t len = net_pkt_get_len(pkt);
    net_pkt_cursor_init(pkt);
    if (!port || len > 1518 || net_pkt_read(pkt, input, len)) {
      net_pkt_unref(pkt);
      printk("FAIL receive\n");
      return 1;
    }
    net_pkt_unref(pkt);
    k_mutex_lock(&switch_lock, K_FOREVER);
    int mask = egress(port, len, k_uptime_get());
    if (mask >= 32) {
      lan_ingress(mask - 32, in, port, input, len);
      k_mutex_unlock(&switch_lock);
      continue;
    }
    for (int i = 0; i < 5; i++) {
      if (!(mask & (1 << i)))
        continue;
      int size = emit_frame(i + 1);
      const struct ethernet_api *api = ports[i]->api;
      struct net_if *iface = net_if_lookup_by_dev(ports[i]);
      struct net_pkt *copy =
          net_pkt_alloc_with_buffer(iface, size, AF_UNSPEC, 0, K_NO_WAIT);
      if (!copy || !size || net_pkt_write(copy, output, size)) {
        if (copy)
          net_pkt_unref(copy);
        k_mutex_unlock(&switch_lock);
        printk("FAIL buffer\n");
        return 1;
      }
      net_pkt_cursor_init(copy);
      int result = api->send(ports[i], copy);
      net_pkt_unref(copy);
      if (result) {
        k_mutex_unlock(&switch_lock);
        printk("FAIL transmit\n");
        return 1;
      }
    }
    printk("P4 in=%d mask=%d", port, mask);
    for (int p = 1; p <= 5; p++)
      for (int f = 0; f < 5; f++)
        printk(" %u", (unsigned)count(p, f));
    printk("\n");
    k_mutex_unlock(&switch_lock);
  }
}
