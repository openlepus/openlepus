#include "esp_partition.h"
#include "esp_wifi.h"
#include "lfs.h"
#include "mbedtls/platform_util.h"
#include <stdlib.h>
#include <string.h>

#ifndef LFS_READONLY
#error "The device settings volume must be read-only"
#endif

static int read_block(const struct lfs_config *c, lfs_block_t block,
                      lfs_off_t off, void *out, lfs_size_t size) {
  if (block >= c->block_count || off > c->block_size ||
      size > c->block_size - off)
    return LFS_ERR_IO;
  return esp_partition_read(c->context, block * c->block_size + off, out,
                            size) == ESP_OK
             ? 0
             : LFS_ERR_IO;
}

// All caches live in one transient allocation and are wiped on every exit.
struct scratch {
  uint8_t data[4096], read[512], prog[512], file[512], lookahead[16];
};

static bool load(struct scratch *s, const esp_partition_t *part) {
  struct lfs_config c = {.context = (void *)part,
                         .read = read_block,
                         .read_size = 128,
                         .prog_size = 128,
                         .block_size = 4096,
                         .block_count = 80,
                         .block_cycles = -1,
                         .cache_size = 512,
                         .lookahead_size = sizeof(s->lookahead),
                         .lookahead_buffer = s->lookahead,
                         .prog_buffer = s->prog,
                         .read_buffer = s->read};
  lfs_t fs;
  if (lfs_mount(&fs, &c) != 0)
    return false;
  lfs_file_t file;
  struct lfs_file_config fc = {.buffer = s->file};
  bool ok = false;
  if (lfs_file_opencfg(&fs, &file, "/.settings", LFS_O_RDONLY, &fc) == 0) {
    ok = lfs_file_size(&fs, &file) == sizeof(s->data) &&
         lfs_file_read(&fs, &file, s->data, sizeof(s->data)) == sizeof(s->data);
    lfs_file_close(&fs, &file);
  }
  lfs_unmount(&fs);
  return ok;
}

// Tasmota 16.1.0 TSettings, little-endian C2. Read just the active pair
// from its NUL-delimited text pool. Never try a fallback SSID.
static bool configure(const uint8_t *data, uint8_t *hotspot) {
  uint32_t crc;
  memcpy(&crc, data + 4092, sizeof(crc));
  if (~lfs_crc(0, data, 4092) != crc)
    return false;
  if (data[0xf36] != 5 || data[2] != 0 || data[3] != 16 ||
      memcmp(data + 8, "\x00\x00\x01\x10", 4) != 0 || data[0xec8] > 1)
    return false;
  const unsigned slot = data[0xec8];
  const uint8_t *p = data + 0x17, *end = p + 699;
  const uint8_t *ssid = NULL, *key = NULL;
  size_t n = 0, k = 0;
  for (unsigned i = 0; i < 8; i++) {
    const uint8_t *nul = memchr(p, 0, end - p);
    if (!nul)
      return false;
    if (i == 4 + slot) {
      ssid = p;
      n = nul - p;
    }
    if (i == 6 + slot) {
      key = p;
      k = nul - p;
    }
    p = nul + 1;
  }
  wifi_config_t config = {0};
  if (!n || n > sizeof(config.sta.ssid) || k < 8 ||
      k > sizeof(config.sta.password))
    return false;
#ifdef SAVED_HOTSPOT
  if (hotspot) {
    // A 64-digit raw PSK belongs to the upstream SSID. Only a printable
    // WPA2 passphrase can be reused under our separate network name.
    if (k > 63 || (n == sizeof(HOTSPOT_NAME) - 1 &&
                   !memcmp(ssid, HOTSPOT_NAME, n)))
      return false;
    for (size_t i = 0; i < k; ++i)
      if (key[i] < 32 || key[i] > 126)
        return false;
    memcpy(hotspot, key, k);
    return true;
  }
#endif
#if CONFIG_IDF_TARGET_ESP32C2
  memcpy(config.sta.ssid, ssid, n);
  memcpy(config.sta.password, key, k);
  config.sta.threshold.rssi = -127;
  config.sta.pmf_cfg.capable = true;

  config.sta.threshold.authmode = WIFI_AUTH_WPA2_PSK;
  config.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
  config.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;
  config.sta.failure_retry_cnt = 2;
  uint8_t target[33] = {0};
  memcpy(target, ssid, n);
  wifi_scan_config_t filter = {.ssid = target,
                               .show_hidden = true,
                               .scan_time.active = {.min = 100, .max = 300}};
  wifi_ap_record_t found = {0};
  uint16_t count = 1;
  if (esp_wifi_scan_start(&filter, true) == ESP_OK &&
      esp_wifi_scan_get_ap_records(&count, &found) == ESP_OK && count) {
    config.sta.channel = found.primary;
  }
  esp_err_t result = esp_wifi_set_config(WIFI_IF_STA, &config);
  mbedtls_platform_zeroize(&found, sizeof(found));
  mbedtls_platform_zeroize(target, sizeof(target));
  mbedtls_platform_zeroize(&config, sizeof(config));
  return result == ESP_OK;
#else
  return false;
#endif
}

static bool read_profile(uint8_t *hotspot) {
  const esp_partition_t *p = esp_partition_find_first(
      ESP_PARTITION_TYPE_DATA, ESP_PARTITION_SUBTYPE_DATA_SPIFFS, "spiffs");
  if (!p || p->address != 0x3b0000 || p->size != 0x50000 || p->encrypted)
    return false;
  struct scratch *s = calloc(1, sizeof(*s));
  if (!s)
    return false;
  bool ok = load(s, p) && configure(s->data, hotspot);
  mbedtls_platform_zeroize(s, sizeof(*s));
  free(s);
  return ok;
}

#ifdef TRIAL_SAVED_STA
bool trial_load_sta(void) { return read_profile(NULL); }
#endif

#ifdef SAVED_HOTSPOT
bool saved_hotspot(unsigned char *key) { return read_profile(key); }
#endif
