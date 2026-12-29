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
static int dhcp, dns;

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
  int n = recvfrom(port == 67 ? dhcp : dns, buf + 6, 1473, MSG_DONTWAIT,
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
  sendto(port == 67 ? dhcp : dns, body, n, MSG_DONTWAIT,
         (struct sockaddr *)&dest, sizeof(dest));
}

int32_t moonbit_rt_get_random(moonbit_bytes_t bytes) {
  esp_fill_random(bytes, Moonbit_array_length(bytes));
  return 0;
}
