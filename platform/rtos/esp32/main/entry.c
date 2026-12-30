#include "power.h"
#include "mbedtls/platform_util.h"
#include "esp_chip_info.h"
#include "esp_event.h"
#include "esp_flash.h"
#include "esp_heap_caps.h"
#include "esp_idf_version.h"
#include "esp_netif.h"
#include "esp_private/esp_clk.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "lwip/sockets.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#if CONFIG_IDF_TARGET_ESP32C3
#include "budget.inc"
#include "esp_eth.h"
#include "esp_eth_mac_openeth.h"
#else
#include "esp_wifi.h"
#include "nvs_flash.h"
#endif

static unsigned requests, startup_low, ready_free;
static void stats(const char *phase) {
  printf("MEM %s count=%u free=%u low=%u largest=%u stack_free=%u\n",
         phase, requests, (unsigned)heap_caps_get_free_size(MALLOC_CAP_8BIT),
         (unsigned)heap_caps_get_minimum_free_size(MALLOC_CAP_8BIT),
         (unsigned)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT),
         (unsigned)uxTaskGetStackHighWaterMark(NULL));
}
// One event-loop writer per physical interface. The device task samples
// both directions together. Guest fixtures count IP bytes outside OpenETH.
static esp_netif_t *iface;
#ifdef LAB_APSTA
static esp_netif_t *downstream;
#endif
#if CONFIG_IDF_TARGET_ESP32C2
esp_netif_t *management_netif(void) { return iface; }
#endif
static portMUX_TYPE lock = portMUX_INITIALIZER_UNLOCKED;
static uint64_t rx[3], tx[3];
void link_bytes(int link, int outgoing, unsigned size) {
  if (link < 0 || link > 2)
    return;
  portENTER_CRITICAL(&lock);
  (outgoing ? tx : rx)[link] += size;
  portEXIT_CRITICAL(&lock);
}
static void traffic(void *arg, esp_event_base_t base, int32_t id, void *data) {
  const ip_event_tx_rx_t *p = data;
#ifdef LAB_APSTA
  if (p->esp_netif == downstream)
    link_bytes(1, p->dir == ESP_NETIF_TX, p->len);
#endif
  if (p->esp_netif == iface)
    link_bytes(0, p->dir == ESP_NETIF_TX, p->len);
}
#ifdef TRIAL_SAVED_STA
static esp_timer_handle_t retry;
static void retry_sta(void *arg) { esp_wifi_connect(); }
static void station_event(void *arg, esp_event_base_t base, int32_t id,
                          void *data) {
  if (id == WIFI_EVENT_STA_DISCONNECTED) {
    const wifi_event_sta_disconnected_t *event = data;
    printf("STA disconnected reason=%u\n", (unsigned)event->reason);
    esp_timer_start_once(retry, 5000000);
  } else if (id == WIFI_EVENT_STA_CONNECTED) {
    esp_timer_stop(retry);
  }
}
#endif

static void network(const unsigned char *passphrase) {
  ESP_ERROR_CHECK(esp_netif_init());
  ESP_ERROR_CHECK(esp_event_loop_create_default());
#if CONFIG_IDF_TARGET_ESP32C3
  esp_netif_config_t cfg = ESP_NETIF_DEFAULT_ETH();
  iface = esp_netif_new(&cfg);
  eth_mac_config_t mc = ETH_MAC_DEFAULT_CONFIG();
  eth_phy_config_t pc = ETH_PHY_DEFAULT_CONFIG();
  pc.autonego_timeout_ms = 100;
  esp_eth_mac_t *mac = esp_eth_mac_new_openeth(&mc);
  esp_eth_phy_t *phy = esp_eth_phy_new_dp83848(&pc);
  esp_eth_config_t ec = ETH_DEFAULT_CONFIG(mac, phy);
  esp_eth_handle_t driver;
  ESP_ERROR_CHECK(esp_eth_driver_install(&ec, &driver));
  ESP_ERROR_CHECK(esp_netif_attach(iface, esp_eth_new_netif_glue(driver)));
  ESP_ERROR_CHECK(esp_eth_start(driver));
  esp_netif_ip_info_t ip = {0};
  for (int i = 0; i < 150 && !ip.ip.addr; i++) {
    vTaskDelay(pdMS_TO_TICKS(100));
    ESP_ERROR_CHECK(esp_netif_get_ip_info(iface, &ip));
  }
  if (!ip.ip.addr)
    abort();
#else
  ESP_ERROR_CHECK(nvs_flash_init());
#ifdef LAB_SETUP
  extern esp_netif_t *ap_create(void);
  iface = ap_create();
#else
  iface = esp_netif_create_default_wifi_sta();
#ifdef LAB_APSTA
  extern esp_netif_t *ap_create(void);
  downstream = ap_create();
#endif
#endif
  wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
  ESP_ERROR_CHECK(esp_wifi_init(&cfg));
  ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));
#ifdef LAB_SETUP
  extern void ap_start(const unsigned char *passphrase);
  ap_start(passphrase);
#else
#ifndef LAB_APSTA
  ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
#endif
#ifdef TRIAL_SAVED_STA
  extern bool trial_load_sta(void);
  const esp_timer_create_args_t args = {.callback = retry_sta,
                                        .name = "sta_retry"};
  ESP_ERROR_CHECK(esp_timer_create(&args, &retry));
  ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID,
                                             station_event, NULL));
#ifdef LAB_APSTA
  extern void ap_start(const unsigned char *passphrase);
  ap_start(passphrase);
#else
  ESP_ERROR_CHECK(esp_wifi_start());
#endif
  ESP_ERROR_CHECK(esp_wifi_set_bandwidth(WIFI_IF_STA, WIFI_BW_HT20));
  ESP_ERROR_CHECK(esp_wifi_set_ps(WIFI_PS_NONE));
  if (trial_load_sta() && esp_wifi_connect() != ESP_OK)
    esp_timer_start_once(retry, 5000000);
#else
  ESP_ERROR_CHECK(esp_wifi_start());
  wifi_config_t saved;
  ESP_ERROR_CHECK(esp_wifi_get_config(WIFI_IF_STA, &saved));
  if (saved.sta.ssid[0])
    ESP_ERROR_CHECK(esp_wifi_connect());
#endif
#endif
#endif
  ESP_ERROR_CHECK(
      esp_event_handler_register(IP_EVENT, IP_EVENT_TX_RX, traffic, NULL));
  ESP_ERROR_CHECK(esp_netif_tx_rx_event_enable(iface));
#ifdef LAB_APSTA
  ESP_ERROR_CHECK(esp_netif_tx_rx_event_enable(downstream));
#endif
}

extern void moonbit_init(void), moonbit_allocator_init(void);
extern int32_t run_device(void);
void moonbit_runtime_init(int argc, char **argv) { moonbit_allocator_init(); }
void moonbit_eprintln(const void *message) { puts("MoonBit diagnostic"); }
_Noreturn void moonbit_panic(void) { abort(); }
int64_t clock_ms(void) { return esp_timer_get_time() / 1000; }
int guarded_power(void) {
#ifdef POWER_TRIAL
  return 1;
#else
  return 0;
#endif
}
#ifndef POWER_TRIAL
int check_power(int op, const unsigned char *value) { return 0; }
#endif
int relay_write(int state) {
#ifdef POWER_TRIAL
  state = power_write(state);
#endif
  printf("GPIO %d at %ld\n", state, (long)clock_ms());
  return state;
}
extern const char _binary_index_html_gz_start[], _binary_index_html_gz_end[];
extern const char _binary_app_js_gz_start[], _binary_app_js_gz_end[];
extern const char _binary_style_css_gz_start[], _binary_style_css_gz_end[];
extern const char _binary_icons_svg_gz_start[], _binary_icons_svg_gz_end[];
extern const char _binary_mark_webp_gz_start[], _binary_mark_webp_gz_end[];
// Only native device data uses this scratch space. MoonBit takes a copy
// before the next observation, including while a partial response is pending.
static char input[1536];
int native_size(void) { return strlen(input); }
void native_copy(void *dst) { memcpy(dst, input, strlen(input)); }
void session_copy(void *dst) {
#ifdef POWER_TRIAL
  memcpy(dst, power_session(), 32);
#endif
}

static const char *asset(int id, int *size) {
#define ASSET(i, name)                                                         \
  case i:                                                                      \
    *size = _binary_##name##_gz_end - _binary_##name##_gz_start;               \
    return _binary_##name##_gz_start
  switch (id) {
    ASSET(1, index_html);
    ASSET(9, app_js);
    ASSET(10, style_css);
    ASSET(11, icons_svg);
    ASSET(12, mark_webp);
  default:
    abort();
  }
#undef ASSET
}
int asset_size(int id) {
  int size;
  asset(id, &size);
  return size;
}

static int listener;
static void serve(void) {
  listener = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_port = htons(80)};
  if (listener < 0 || bind(listener, (struct sockaddr *)&addr, sizeof(addr)) ||
      listen(listener, 3) || fcntl(listener, F_SETFL, O_NONBLOCK))
    abort();
}
int web_accept(void) {
  int fd = accept(listener, NULL, NULL);
  if (fd >= 0 && fcntl(fd, F_SETFL, O_NONBLOCK)) {
    close(fd);
    return -1;
  }
  return fd;
}
void web_close(int fd) {
  // Bound lwIP FIN retries under memory pressure. Setting this earlier
  // could time out nonblocking writes waiting for the TCP/IP thread.
  struct timeval limit = {.tv_usec = portTICK_PERIOD_MS * 1000};
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit));
  close(fd);
}

// Return zero for backpressure, negative for EOF or failure.
static int progress(int n) {
  if (n > 0)
    return n;
  return n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) ? 0 : -1;
}
int web_read(int fd, char *buf, int offset, int size) {
  return progress(recv(fd, buf + offset, size, MSG_DONTWAIT));
}
int web_write(int fd, const char *buf, int offset, int size) {
  return progress(send(fd, buf + offset, size, MSG_DONTWAIT));
}
int asset_write(int fd, int id, int offset, int size) {
  int length;
  const char *data = asset(id, &length);
  if (offset < 0 || offset > length || size < 0 || size > length - offset)
    abort();
  return web_write(fd, data, offset, size);
}
int web_wait(int fd, int writing) {
  if (fd < 0)
    fd = listener;
  fd_set set;
  FD_ZERO(&set);
  FD_SET(fd, &set);
  struct timeval timeout = {.tv_usec = portTICK_PERIOD_MS * 1000};
  int ready = select(fd + 1, writing ? NULL : &set,
                     writing ? &set : NULL, NULL, &timeout);
  if (ready < 0)
    vTaskDelay(1);
  return ready;
}
void report_memory(int count) {
  requests = count;
  stats("sample");
}
int profile(void) {
#if defined(LAB_STA)
  return 0;
#elif defined(LAB_SETUP)
  return 1;
#elif defined(LAB_APSTA)
  return 3;
#else
  return 2;
#endif
}
int guest(void) {
#if CONFIG_IDF_TARGET_ESP32C3
  return 1;
#else
  return 0;
#endif
}
int start_services(void) {
#ifdef SAVED_HOTSPOT
  extern bool saved_hotspot(unsigned char *key);
  unsigned char key[64] = {0};
  // A failed preflight must never expose a fallback hotspot or enable the relay.
  if (!saved_hotspot(key)) {
    mbedtls_platform_zeroize(key, sizeof(key));
    extern int manual_recovery(void);
    // Without the saved credentials the recovery page would be unreachable.
    manual_recovery();
    return 0;
  }
  network(key);
  mbedtls_platform_zeroize(key, sizeof(key));
#else
  network(NULL);
#endif
  stats("network");
#if defined(LAB_ROUTER) || (defined(LAB_SETUP) && CONFIG_IDF_TARGET_ESP32C3)
  extern void links_start(void);
  links_start();
#endif
  serve();
  vTaskDelay(pdMS_TO_TICKS(200));
  startup_low = heap_caps_get_minimum_free_size(MALLOC_CAP_8BIT);
  ready_free = heap_caps_get_free_size(MALLOC_CAP_8BIT);
  ESP_ERROR_CHECK(heap_caps_monitor_local_minimum_free_size_start());
  stats("ready");
  return 1;
}
void app_main(void) {
#ifdef POWER_TRIAL
  power_init();
#endif
#if CONFIG_IDF_TARGET_ESP32C3
  check_budget();
#endif
  stats("boot");
  moonbit_init();
  run_device();
}

// ESP32-C2 defaults to nano printf, which cannot consume 64-bit arguments.
// Keep full-range millisecond timestamps and byte counters as JSON numbers.
static const char *decimal64(char buf[21], uint64_t value) {
  char *end = buf + 20;
  *end = '\0';
  do {
    *--end = (char)('0' + value % 10);
    value /= 10;
  } while (value);
  return end;
}

static char meter_json[180];

void meter_publish(int enabled, int fresh, int mv, int ma, int mw, int mwh,
                   int discovery) {
  snprintf(meter_json, sizeof meter_json,
           "\"mdns\":%d,\"mdns_name\":\"plug.local\",\"meter\":%d,\"fresh\":%d,"
           "\"mv\":%d,\"ma\":%d,\"mw\":%d,\"mwh\":%d,",
           discovery, enabled, fresh, mv, ma, mw, mwh);
}

#if defined(LAB_STA) || defined(LAB_APSTA)
extern const char *station_json(esp_netif_t *iface, uint32_t ip);
#endif
#if CONFIG_IDF_TARGET_ESP32C3
static char virtual_json[160];
void virtual_lease(uint32_t ip, uint32_t server, uint32_t duration,
                   uint32_t remaining, int state) {
  const esp_ip4_addr_t address = {.addr = htonl(ip)};
  const esp_ip4_addr_t source = {.addr = htonl(server)};
  snprintf(virtual_json, sizeof virtual_json,
           "\"wan_ip\":\"" IPSTR "\",\"server\":\"" IPSTR "\","
           "\"lease_s\":%u,\"left_s\":%u,\"dhcp_state\":%d,",
           IP2STR(&address), IP2STR(&source), (unsigned)duration,
           (unsigned)remaining, state);
}
#endif

void snapshot_hardware(int leases, int answers, int wan_up) {
  esp_netif_ip_info_t ip = {0};
  esp_netif_get_ip_info(iface, &ip);
  const char *station = "";
#ifdef LAB_ROUTER
  if (wan_up)
    station = virtual_json;
#endif
#if defined(LAB_STA) || defined(LAB_APSTA)
  station = station_json(iface, ip.ip.addr);
#ifdef LAB_APSTA
  wan_up = ip.ip.addr != 0;
#endif
#endif
  uint64_t r[3], t[3];
  portENTER_CRITICAL(&lock);
  memcpy(r, rx, sizeof(r));
  memcpy(t, tx, sizeof(t));
  portEXIT_CRITICAL(&lock);
  esp_chip_info_t chip;
  esp_chip_info(&chip);
  const char *model = chip.model == CHIP_ESP32C3   ? "esp32c3"
                      : chip.model == CHIP_ESP32C2 ? "esp32c2"
                                                   : "unknown";
  uint32_t flash = 0;
  if (esp_flash_get_size(NULL, &flash) != ESP_OK)
    flash = 0;
  char digits[7][21];
  const int64_t ms = clock_ms();
  int n = snprintf(
      input, sizeof(input),
      "{%s%s"
#ifdef LAB_APSTA
      "\"hotspot\":\"" HOTSPOT_NAME "\","
#endif
      "\"chip\":\"%s\",\"arch\":\"" CONFIG_IDF_TARGET_ARCH
      "\",\"guest\":%s,\"profile\":%d,"
      "\"guarded\":%d,\"cores\":%u,\"cpu_hz\":%d,\"flash_bytes\":%u,"
      "\"heap_bytes\":%u,\"free_bytes\":%u,\"low_bytes\":%u,"
      "\"startup_low_bytes\":%u,\"ready_free_bytes\":%u,"
      "\"largest_bytes\":%u,\"uptime_s\":%u,"
      "\"ms\":%s,\"idf\":\"%d.%d.%d\",\"kernel\":\"" tskKERNEL_VERSION_NUMBER
      "\","
      "\"ip\":\"" IPSTR "\",\"gateway\":\"" IPSTR "\","
      "\"rx\":[%s,%s,%s],\"tx\":[%s,%s,%s],"
      "\"leases\":%d,\"answers\":%d,\"wan\":%d}",
      meter_json, station, model, guest() ? "true" : "false", profile(), guarded_power(), (unsigned)chip.cores,
      esp_clk_cpu_freq(), (unsigned)flash,
      (unsigned)heap_caps_get_total_size(MALLOC_CAP_8BIT),
      (unsigned)heap_caps_get_free_size(MALLOC_CAP_8BIT),
      (unsigned)heap_caps_get_minimum_free_size(MALLOC_CAP_8BIT), startup_low,
      ready_free, (unsigned)heap_caps_get_largest_free_block(MALLOC_CAP_8BIT),
      (unsigned)(ms / 1000), decimal64(digits[0], ms), ESP_IDF_VERSION_MAJOR,
      ESP_IDF_VERSION_MINOR, ESP_IDF_VERSION_PATCH, IP2STR(&ip.ip),
      IP2STR(&ip.gw), decimal64(digits[1], r[0]), decimal64(digits[2], r[1]),
      decimal64(digits[3], r[2]), decimal64(digits[4], t[0]),
      decimal64(digits[5], t[1]), decimal64(digits[6], t[2]), leases, answers,
      wan_up);
  if (n < 0 || n >= sizeof(input)) {
    strcpy(input, "{}");
  }
}

#ifdef SAVED_HOTSPOT
int recovery_page(int token) {
  snprintf(input, sizeof(input),
           "<title>OpenLepus</title><h1>Safeboot</h1>"
           "<p>OpenLepus stays installed across restarts. Disconnect the load. Keep the original application and backup ready. "
           "This will turn off the outlet and restart into recovery.</p>"
           "<button onclick=\"if(confirm('Restart into Safeboot?')){"
           "this.disabled=true;fetch('/recovery',{method:'POST',"
           "headers:{'X-OpenLepus-Recovery':'%d'}})"
           ".then(()=>location.reload())}\">Restart into Safeboot</button>",
           token);
  return 13;
}
#elif defined(SAFEBOOT_TRIAL)
int trial_view(int nonce) {
  if (!nonce) {
#if defined(TRIAL_SAVED_STA) || defined(POWER_TRIAL)
    strcpy(input, "<title>OpenLepus</title>Automatic return to recovery. "
                  "Confirmation disabled.");
#else
    strcpy(input, "<title>OpenLepus</title>Confirmed");
#endif
  } else {
    snprintf(input, sizeof(input),
             "<title>OpenLepus trial</title><h1>Trial boot</h1>"
             "Recovery starts after five minutes without confirmation. "
             "<button onclick=\"this.disabled=true;fetch('/trial/confirm',"
             "{method:'POST',headers:{'X-OpenLepus-Trial':'%d'}})"
             ".then(r=>location.reload())\">Keep this image</button>",
             nonce);
  }
  return 13;
}
int trial_ack(void) {
  strcpy(input, "{\"confirmed\":true}");
  return 14;
}
#endif
