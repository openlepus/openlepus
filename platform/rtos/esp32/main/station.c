// Copy the active lease on the TCP/IP thread. No lwIP pointer escapes the call.
#include "esp_netif.h"
#include "esp_netif_net_stack.h"
#include "lwip/dhcp.h"
#include "lwip/dns.h"
#ifdef INTERNET_TRIAL
#include "lwip/lwip_napt.h"
#include "lwip/stats.h"
#endif
#include "lwip/prot/dhcp.h"
#include <stdio.h>
#include <string.h>
#if CONFIG_IDF_TARGET_ESP32C2
#include "esp_wifi.h"
#endif

struct station {
  esp_netif_t *iface;
  uint32_t ip;
  ip4_addr_t server, dns;
  uint32_t seconds, remaining;
  int state;
#ifdef INTERNET_TRIAL
  struct stats_ip_napt nat;
#endif
};

static esp_err_t lease_info(void *context) {
  struct station *s = context;
#ifdef INTERNET_TRIAL
  ip_napt_get_stats(&s->nat);
#endif
  struct netif *net = esp_netif_get_netif_impl(s->iface);
  if (!net || !netif_is_up(net) || !netif_is_link_up(net) || !s->ip ||
      netif_ip4_addr(net)->addr != s->ip)
    return ESP_OK;
  const ip_addr_t *resolver = dns_getserver(0);
  if (resolver && IP_IS_V4(resolver))
    s->dns = *ip_2_ip4(resolver);
  const struct dhcp *lease = netif_dhcp_data(net);
  if (!lease || !dhcp_supplied_address(net))
    return ESP_OK;
  s->state = lease->state == DHCP_STATE_RENEWING    ? 2
             : lease->state == DHCP_STATE_REBINDING ? 3
                                                    : 1;
  if (IP_IS_V4(&lease->server_ip_addr))
    s->server = *ip_2_ip4(&lease->server_ip_addr);
  s->seconds = lease->offered_t0_lease;
  if (s->seconds != UINT32_MAX && lease->t0_timeout > lease->lease_used)
    s->remaining =
        (lease->t0_timeout - lease->lease_used) * DHCP_COARSE_TIMER_SECS;
  return ESP_OK;
}

#if CONFIG_IDF_TARGET_ESP32C2
static const char *security(wifi_auth_mode_t mode) {
  switch (mode) {
  case WIFI_AUTH_OPEN:
    return "Open";
  case WIFI_AUTH_WEP:
    return "WEP";
  case WIFI_AUTH_WPA_PSK:
    return "WPA";
  case WIFI_AUTH_WPA2_PSK:
    return "WPA2";
  case WIFI_AUTH_WPA_WPA2_PSK:
    return "WPA/WPA2";
  case WIFI_AUTH_WPA3_PSK:
    return "WPA3";
  case WIFI_AUTH_WPA2_WPA3_PSK:
    return "WPA2/WPA3";
  case WIFI_AUTH_WPA2_ENTERPRISE:
    return "WPA2 Enterprise";
  case WIFI_AUTH_OWE:
    return "OWE";
  default:
    return "";
  }
}
#endif

// The device pump owns the scratch space until the snapshot is serialized.
const char *station_json(esp_netif_t *iface, uint32_t ip) {
#ifdef INTERNET_TRIAL
  static char json[448];
#else
  static char json[320];
#endif
  struct station s = {.iface = iface, .ip = ip};
  if (esp_netif_tcpip_exec(lease_info, &s) != ESP_OK)
    return "";
  char ssid[65] = {0};
  int channel = 0, signal = 0;
  const char *auth = "";
#if CONFIG_IDF_TARGET_ESP32C2
  wifi_ap_record_t ap;
  if (esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
    // SSIDs may contain quotes or non-UTF-8 bytes. Never serialize credentials.
    const char hex[] = "0123456789abcdef";
    for (int i = 0; i < 32 && ap.ssid[i]; i++) {
      ssid[2 * i] = hex[ap.ssid[i] >> 4];
      ssid[2 * i + 1] = hex[ap.ssid[i] & 15];
    }
    channel = ap.primary;
    signal = ap.rssi;
    auth = security(ap.authmode);
  }
#endif
  int n = snprintf(
      json, sizeof json,
#ifdef INTERNET_TRIAL
      "\"nat_max\":%u,\"nat_tcp\":%u,\"nat_udp\":%u,\"nat_evicted\":%u,"
#endif
      "\"dhcp_state\":%d,\"server\":\"" IPSTR "\",\"resolver\":\"" IPSTR "\","
      "\"lease_s\":%u,\"left_s\":%u,\"ssid_hex\":\"%s\",\"channel\":%d,"
      "\"rssi\":%d,\"auth\":\"%s\",",
#ifdef INTERNET_TRIAL
      (unsigned)IP_NAPT_MAX, (unsigned)s.nat.nr_active_tcp,
      (unsigned)s.nat.nr_active_udp, (unsigned)s.nat.nr_forced_evictions,
#endif
      s.state, IP2STR(&s.server), IP2STR(&s.dns), (unsigned)s.seconds,
      (unsigned)s.remaining, ssid, channel, signal, auth);
  return n > 0 && n < sizeof json ? json : "";
}
