#include "power.h"
#include "esp_flash.h"
#include "esp_ota_ops.h"
#include "esp_random.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "mbedtls/sha256.h"
#include "nvs_flash.h"
#include <stdio.h>
#include <string.h>

// Never mutate the shared flash descriptor while other tasks are reading.
extern esp_err_t __real_esp_flash_read(esp_flash_t *, void *, uint32_t,
                                       uint32_t);
esp_err_t __wrap_esp_flash_read(esp_flash_t *chip, void *buf, uint32_t off,
                                uint32_t len) {
  if (esp_flash_default_chip && (!chip || chip == esp_flash_default_chip)) {
    esp_flash_t single = *esp_flash_default_chip;
    single.read_mode = SPI_FLASH_FASTRD;
    return __real_esp_flash_read(&single, buf, off, len);
  }
  return __real_esp_flash_read(chip, buf, off, len);
}

static const esp_partition_t *safe, *app, *meta;
static uint8_t image[32];
static esp_timer_handle_t timer;
static int64_t start;
static int nonce;

static const esp_partition_t *part(int type, int subtype, const char *name,
                                   unsigned addr, unsigned size) {
  const esp_partition_t *p = esp_partition_find_first(type, subtype, NULL);
  return p && !strcmp(name, p->label) && p->address == addr &&
                 p->size == size && !p->encrypted
             ? p
             : NULL;
}

// Check both access paths, including both OTA sectors after an erase.
static bool compare_reads(const esp_partition_t *p, bool blank) {
  const void *ptr;
  esp_partition_mmap_handle_t handle;
  if (esp_partition_mmap(p, 0, p->size, ESP_PARTITION_MMAP_DATA, &ptr,
                         &handle) != ESP_OK)
    return false;
  uint8_t buf[512];
  bool ok = true;
  for (unsigned i = 0; ok && i < p->size; i += sizeof(buf)) {
    ok = esp_partition_read(p, i, buf, sizeof(buf)) == ESP_OK &&
         !memcmp(buf, (const uint8_t *)ptr + i, sizeof(buf));
    if (blank)
      for (unsigned j = 0; ok && j < sizeof(buf); j++)
        ok = buf[j] == 0xff;
  }
#if CONFIG_IDF_TARGET_ESP32C2
  if (ok && p == safe) {
    // Pinned factory partition, including its erased padding.
    const uint8_t expected[] = {0x24, 0x23, 0xfd, 0xdb, 0x0a, 0xe6, 0xaf, 0x80,
                                0x32, 0x52, 0x2f, 0x96, 0x58, 0x6d, 0x45, 0x49,
                                0xf3, 0x39, 0x9d, 0x42, 0x2d, 0xe1, 0x3a, 0x71,
                                0xbb, 0xaa, 0x89, 0x72, 0xdc, 0x66, 0x0b, 0xf6};
    uint8_t digest[32];
    ok = mbedtls_sha256(ptr, p->size, digest, 0) == 0 &&
         !memcmp(digest, expected, sizeof(expected));
  }
#endif
  esp_partition_munmap(handle);
  return ok;
}

int trial_verify(void) {
  app = part(0, 16, "app0", 0xe0000, 0x2d0000);
  safe = part(0, 0, "safeboot", 0x10000, 0xd0000);
  meta = part(1, 0, "otadata", 0xe000, 0x2000);
#if CONFIG_IDF_TARGET_ESP32C3
  // Only the guest duplicates this binary into factory as a boot witness.
  if (safe && esp_ota_get_running_partition() == safe) {
    puts("RECOVERY factory 0x10000");
    return 0;
  }
#endif
  uint8_t digest[32];
  uint32_t size;
  return app && safe && meta && esp_flash_get_size(NULL, &size) == ESP_OK &&
         size == 0x400000 && part(1, 2, "nvs", 0x9000, 0x5000) &&
         part(1, 0x82, "spiffs", 0x3b0000, 0x50000) &&
         esp_ota_get_app_partition_count() == 1 &&
         esp_ota_get_running_partition() == app &&
         esp_ota_get_boot_partition() == app && compare_reads(meta, false) &&
         compare_reads(safe, false) &&
         esp_partition_get_sha256(safe, digest) == ESP_OK &&
         esp_partition_get_sha256(app, image) == ESP_OK;
}

int trial_receipt(void) {
#ifdef POWER_TRIAL
  return 0;
#endif
  nvs_handle_t h;
  if (nvs_flash_init() != ESP_OK ||
      nvs_open("ol_trial", NVS_READONLY, &h) != ESP_OK)
    return 0;
  uint8_t saved[32];
  size_t n = sizeof(saved);
  bool match = nvs_get_blob(h, "image", saved, &n) == ESP_OK &&
               n == sizeof(saved) && !memcmp(saved, image, n);
  nvs_close(h);
  if (match)
    puts("TRIAL confirmed boot");
  return match;
}

static bool recover(void) {
  return esp_ota_set_boot_partition(safe) == ESP_OK &&
         compare_reads(meta, true) && esp_ota_get_boot_partition() == safe;
}

static void expire(void *arg) {
#ifdef POWER_TRIAL
  power_stop();
#endif
  puts("TRIAL expired");
  esp_restart();
}

int trial_arm(void) {
  esp_timer_create_args_t args = {.callback = expire, .name = "trial"};
#ifdef POWER_TRIAL
  const int64_t duration = POWER_WINDOW_US;
#else
  const int64_t duration = 300000000;
#endif
  if (!recover())
    return 0;
  start = esp_timer_get_time();
  if (esp_timer_create(&args, &timer) != ESP_OK ||
      esp_timer_start_once(timer, duration) != ESP_OK)
    esp_restart();
  nonce = (esp_random() & 0x7fffffff) | 1;
  puts("TRIAL armed");
  return 1;
}

int64_t trial_elapsed(void) { return esp_timer_get_time() - start; }
#ifdef SAVED_HOTSPOT
int recovery_token(void) {
  if (!nonce)
    nonce = (esp_random() & 0x7fffffff) | 1;
  return nonce;
}

int manual_recovery(void) {
  // Only change the next boot on explicit request or unusable Wi-Fi settings.
  power_stop();
  if (!recover())
    return 503;
  esp_restart();
}
#endif
int trial_nonce(void) {
#if defined(TRIAL_SAVED_STA) || defined(POWER_TRIAL)
  // This profile always returns to factory, even on a shared LAN.
  return 0;
#else
  return nonce;
#endif
}

int trial_select(void) {
  // A queued or running expiration wins. Never write while it can restart us.
  if (esp_timer_stop(timer) != ESP_OK || trial_elapsed() >= 300000000)
    esp_restart();
  return esp_ota_set_boot_partition(app) == ESP_OK &&
         compare_reads(meta, false) && esp_ota_get_boot_partition() == app;
}

int trial_save(void) {
  nvs_handle_t h;
  if (nvs_open("ol_trial", NVS_READWRITE, &h) != ESP_OK)
    return 0;
  bool ok = nvs_set_blob(h, "image", image, sizeof(image)) == ESP_OK &&
            nvs_commit(h) == ESP_OK;
  nvs_close(h);
  if (!ok || !trial_receipt())
    return 0;
  nonce = 0;
  return 1;
}

void trial_fail(void) {
  if (recover())
    esp_restart();
  puts("TRIAL recovery write failed");
  abort();
}
