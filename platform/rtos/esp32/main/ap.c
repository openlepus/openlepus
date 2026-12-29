// Only compiled for a setup-only C2 image. No STA or SDK DHCP server.
#include "esp_netif.h"
#include "esp_random.h"
#include "esp_wifi.h"
#include "esp_wifi_default.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "lwip/sockets.h"
#include "moonbit.h"

static esp_netif_t *ap;
static int dhcp, dns, mdns = -1;

static int socket_for(int port) {
  return port == 67 ? dhcp : port == 53 ? dns : port == 5353 ? mdns : -1;
}

static int listener(int port);

uint32_t ap_discover(void) {
  mdns = listener(5353);
  struct ip_mreq group = {.imr_multiaddr.s_addr = inet_addr("224.0.0.251"),
                          .imr_interface.s_addr = inet_addr("192.0.2.1")};
  uint8_t ttl = 255, loop = 0;
  int hops = 255;
  if (setsockopt(mdns, IPPROTO_IP, IP_ADD_MEMBERSHIP, &group, sizeof(group)) ||
      setsockopt(mdns, IPPROTO_IP, IP_MULTICAST_IF, &group.imr_interface,
                 sizeof(group.imr_interface)) ||
      setsockopt(mdns, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, sizeof(loop)) ||
      setsockopt(mdns, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, sizeof(ttl)) ||
      setsockopt(mdns, IPPROTO_IP, IP_TTL, &hops, sizeof(hops)))
    abort();
  return esp_random();
}

#if defined(TRIAL_AP) && defined(POWER_TRIAL)
#include "driver/uart.h"
static bool metering;
#endif

int meter_open(void) {
#if defined(TRIAL_AP) && defined(POWER_TRIAL)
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
#if defined(TRIAL_AP) && defined(POWER_TRIAL)
  if (metering) {
    int n = uart_read_bytes(UART_NUM_1, out, 64, 0);
    uart_flush_input(UART_NUM_1);
    uart_tx_chars(UART_NUM_1, (const char *)request, 2);
    return n;
  }
#endif
  return 0;
}

esp_netif_t *ap_create(void) {
  esp_netif_inherent_config_t cfg = ESP_NETIF_INHERENT_DEFAULT_WIFI_AP();
  cfg.flags &= ~ESP_NETIF_DHCP_SERVER;
  esp_netif_ip_info_t ip = {0};
  ip.ip.addr = ip.gw.addr = inet_addr("192.0.2.1");
  ip.netmask.addr = inet_addr("255.255.255.0");
  cfg.ip_info = &ip;
  ap = esp_netif_create_wifi(WIFI_IF_AP, &cfg);
  ESP_ERROR_CHECK(esp_wifi_set_default_wifi_ap_handlers());
  return ap;
}

static int listener(int port) {
  struct ifreq dev = {0};
  ESP_ERROR_CHECK(esp_netif_get_netif_impl_name(ap, dev.ifr_name));
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_port = htons(port)};
  int fd = socket(AF_INET, SOCK_DGRAM, 0), on = 1;
  if (fd < 0 || !dev.ifr_name[0] ||
      setsockopt(fd, SOL_SOCKET, SO_BINDTODEVICE, &dev, sizeof(dev)) ||
      setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, sizeof(on)) ||
      bind(fd, (struct sockaddr *)&addr, sizeof(addr)))
    abort();
  return fd;
}

void ap_start(void) {
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_AP));
#ifdef TRIAL_AP
  wifi_config_t config = {.ap = {
#include "setup.inc"
                              .channel = 6,
                              .authmode = WIFI_AUTH_WPA2_PSK,
                              .max_connection = 4,
                              .pmf_cfg = {.capable = true},
                          }};
  ESP_ERROR_CHECK(esp_wifi_set_config(WIFI_IF_AP, &config));
#else
  wifi_config_t saved;
  ESP_ERROR_CHECK(esp_wifi_get_config(WIFI_IF_AP, &saved));
  if (!saved.ap.ssid[0] || saved.ap.authmode != WIFI_AUTH_WPA2_PSK ||
      strnlen((char *)saved.ap.password, sizeof(saved.ap.password)) < 8)
    abort();
#endif
  ESP_ERROR_CHECK(esp_wifi_start());
  for (unsigned i = 0; i < 100 && !esp_netif_is_netif_up(ap); ++i)
    vTaskDelay(pdMS_TO_TICKS(10));
  if (!esp_netif_is_netif_up(ap))
    abort();
  dhcp = listener(67);
  dns = listener(53);
}

// The owner lends 1501 bytes for one call. Prefix the payload with peer IP
// and port in network order. One extra byte detects oversized datagrams.
int ap_read(int port, uint8_t *buf) {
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

void ap_write(int port, uint32_t address, int target, const uint8_t *body,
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
