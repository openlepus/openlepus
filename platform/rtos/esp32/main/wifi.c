// All UDP descriptors belong to the device pump. Only AP builds bind 53/67.
#include "esp_netif.h"
#include "esp_random.h"
#include "esp_system.h"
#include "lwip/sockets.h"
#include "moonbit.h"

extern esp_netif_t *management_netif(void);
static int mdns = -1;
#if defined(LAB_SETUP) || defined(LAB_APSTA)
static int dhcp = -1, dns = -1;
#endif
static int socket_for(int port) {
#if defined(LAB_SETUP) || defined(LAB_APSTA)
  if (port == 67)
    return dhcp;
  if (port == 53)
    return dns;
#endif
  return port == 5353 ? mdns : -1;
}
static int listener(esp_netif_t *ap, int port) {
  struct ifreq dev = {0};
  ESP_ERROR_CHECK(esp_netif_get_netif_impl_name(ap, dev.ifr_name));
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_port = htons(port)};
  int fd = socket(AF_INET, SOCK_DGRAM, 0), on = 1;
  if (fd < 0 || !dev.ifr_name[0] ||
      setsockopt(fd, SOL_SOCKET, SO_BINDTODEVICE, &dev, sizeof(dev)) ||
      setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, sizeof(on)) ||
      bind(fd, (struct sockaddr *)&addr, sizeof(addr))) {
    if (fd >= 0)
      close(fd);
    return -1;
  }
  return fd;
}

#if defined(LAB_SETUP) || defined(LAB_APSTA)
void setup_listeners(esp_netif_t *ap) {
  dhcp = listener(ap, 67);
  dns = listener(ap, 53);
  if (dhcp < 0 || dns < 0)
    abort();
}
#endif

void stop_overlap(void) {
#ifdef SAVED_HOTSPOT
  // Restarting app0 with the same overlapping networks would loop forever.
  extern int manual_recovery(void);
  manual_recovery();
  abort();
#else
  esp_restart();
#endif
}

static uint32_t address, mask;
uint32_t wifi_mask(void) { return mask; }

// Rejoin using the actual address after DHCP changes or loss of link.
// Discovery failure must not stop the meter or the trial deadline.
uint32_t wifi_address(void) {
  esp_netif_t *net = management_netif();
  esp_netif_ip_info_t ip = {0};
  uint32_t next = 0;
  if (esp_netif_is_netif_up(net) && esp_netif_get_ip_info(net, &ip) == ESP_OK &&
      ip.netmask.addr)
    next = ntohl(ip.ip.addr);
  mask = ntohl(ip.netmask.addr);
  if (address == next)
    return address;
  if (mdns >= 0)
    close(mdns);
  mdns = -1;
  address = 0;
  if (!next || (mdns = listener(net, 5353)) < 0)
    return 0;
  struct ip_mreq group = {.imr_multiaddr.s_addr = inet_addr("224.0.0.251"),
                          .imr_interface.s_addr = ip.ip.addr};
  uint8_t ttl = 255, loop = 0;
  int hops = 255;
  if (setsockopt(mdns, IPPROTO_IP, IP_ADD_MEMBERSHIP, &group, sizeof(group)) ||
      setsockopt(mdns, IPPROTO_IP, IP_MULTICAST_IF, &group.imr_interface,
                 sizeof(group.imr_interface)) ||
      setsockopt(mdns, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, sizeof(loop)) ||
      setsockopt(mdns, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, sizeof(ttl)) ||
      setsockopt(mdns, IPPROTO_IP, IP_TTL, &hops, sizeof(hops))) {
    close(mdns);
    mdns = -1;
    return 0;
  }
  return address = next;
}

#if defined(POWER_TRIAL)
#include "driver/uart.h"
static bool metering;
#endif

int meter_open(void) {
#if defined(POWER_TRIAL)
  const uart_config_t cfg = {.baud_rate = 4800,
                             .data_bits = UART_DATA_8_BITS,
                             .parity = UART_PARITY_DISABLE,
                             .stop_bits = UART_STOP_BITS_1,
                             .source_clk = UART_SCLK_DEFAULT};
  metering = uart_param_config(UART_NUM_1, &cfg) == ESP_OK &&
             uart_set_pin(UART_NUM_1, 18, 10, -1, -1) == ESP_OK &&
             uart_driver_install(UART_NUM_1, 256, 0, 0, NULL, 0) == ESP_OK;
  return 1;
#else
  return 0;
#endif
}

// No transmit queue. The device pump borrows both buffers for this call only.
int meter_exchange(uint8_t *out, const uint8_t *request) {
#if defined(POWER_TRIAL)
  if (metering) {
    int n = uart_read_bytes(UART_NUM_1, out, 64, 0);
    uart_flush_input(UART_NUM_1);
    uart_tx_chars(UART_NUM_1, (const char *)request, 2);
    return n;
  }
#endif
  return 0;
}

// The owner lends 1501 bytes for one call. Prefix the payload with peer IP
// and port in network order. One extra byte detects oversized datagrams.
int wifi_read(int port, uint8_t *buf) {
  struct sockaddr_in src;
  socklen_t len = sizeof(src);
  int n = recvfrom(socket_for(port), buf + 6, 1473, MSG_DONTWAIT,
                   (struct sockaddr *)&src, &len);
  if (n <= 0 || n > 1472)
    return 0;
  memcpy(buf, &src.sin_addr, 4);
  memcpy(buf + 4, &src.sin_port, 2);
  return n;
}

void wifi_write(int port, uint32_t address, int target, const uint8_t *body,
                int n) {
  struct sockaddr_in dest = {.sin_family = AF_INET,
                             .sin_port = htons(target),
                             .sin_addr.s_addr = htonl(address)};
  sendto(socket_for(port), body, n, MSG_DONTWAIT, (struct sockaddr *)&dest,
         sizeof(dest));
}

int32_t moonbit_rt_get_random(moonbit_bytes_t bytes) {
  esp_fill_random(bytes, Moonbit_array_length(bytes));
  return 0;
}
