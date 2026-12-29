// OpenLepus owns the downstream DHCP socket in both AP profiles.
#include "esp_netif.h"
#include "esp_random.h"
#include "esp_wifi.h"
#include "esp_wifi_default.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "lwip/sockets.h"
#include "moonbit.h"

static esp_netif_t *ap;
extern void setup_listeners(esp_netif_t *ap);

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

void ap_start(void) {
#ifdef LAB_APSTA
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_APSTA));
#else
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_AP));
#endif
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
  setup_listeners(ap);
#ifdef LAB_APSTA
  ESP_ERROR_CHECK(esp_netif_napt_enable(ap));
#endif
}
