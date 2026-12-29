#include "power.h"
#include "driver/gpio.h"
#include "esp_system.h"
#include "freertos/FreeRTOS.h"
#include "mbedtls/constant_time.h"
#include "mbedtls/sha256.h"

#include "esp_random.h"
#include <stdio.h>
#include <string.h>

#ifdef OWNER_FILE
static unsigned char pin_hash[32];
int owner_pin(const unsigned char *pin) {
  return mbedtls_sha256(pin, 6, pin_hash, 0) == 0;
}
#else
static const unsigned char pin_hash[32] = {
#include "pin.inc"
};
#endif
static char session[33];
static portMUX_TYPE gate = portMUX_INITIALIZER_UNLOCKED;
static bool stopped;
extern int64_t trial_elapsed(void);

// The owner serializes access. A successful unlock replaces the old session.
int check_power(int op, const unsigned char *value) {
  if (op != 15)
    return session[0] && !mbedtls_ct_memcmp(value, session, 32);
  unsigned char digest[32];
  if (mbedtls_sha256(value, 6, digest, 0) ||
      mbedtls_ct_memcmp(digest, pin_hash, sizeof(digest)))
    return 0;
  unsigned char random[16];
  esp_fill_random(random, sizeof(random));
  for (unsigned i = 0; i < sizeof(random); ++i)
    snprintf(session + i * 2, 3, "%02x", (unsigned)random[i]);
  return 1;
}

const char *power_session(void) { return session; }

// GPIO6 is active high only on the verified board. The guest never drives it.
static int drive(int high) {
#if CONFIG_IDF_TARGET_ESP32C2
  if (gpio_set_level(GPIO_NUM_6, high) != ESP_OK ||
      gpio_get_level(GPIO_NUM_6) != high) {
    gpio_set_level(GPIO_NUM_6, 0);
    return -1;
  }
#endif
  return high;
}

void power_stop(void) {
  portENTER_CRITICAL(&gate);
  stopped = true;
  drive(0);
  portEXIT_CRITICAL(&gate);
}

void power_init(void) {
#if CONFIG_IDF_TARGET_ESP32C2
  ESP_ERROR_CHECK(gpio_set_level(GPIO_NUM_6, 0));
  const gpio_config_t cfg = {.pin_bit_mask = 1ULL << GPIO_NUM_6,
                             .mode = GPIO_MODE_INPUT_OUTPUT,
                             .pull_down_en = GPIO_PULLDOWN_ENABLE};
  ESP_ERROR_CHECK(gpio_config(&cfg));
  ESP_ERROR_CHECK(drive(0));
#endif
  ESP_ERROR_CHECK(esp_register_shutdown_handler(power_stop));
}

int power_write(int state) {
  portENTER_CRITICAL(&gate);
  int level = drive(state && !stopped && trial_elapsed() < 299000000);
  portEXIT_CRITICAL(&gate);
  return level;
}
