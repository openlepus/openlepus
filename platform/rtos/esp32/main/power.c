#include "power.h"
#include "driver/gpio.h"
#include "esp_system.h"
#include "mbedtls/constant_time.h"
#include "mbedtls/sha256.h"
#include "freertos/FreeRTOS.h"

static const unsigned char hashes[32][32] = {
#include "tickets.inc"
};
static uint32_t spent;
static portMUX_TYPE gate = portMUX_INITIALIZER_UNLOCKED;
static bool stopped;
extern int64_t trial_elapsed(void);

// Only the device loop consumes tickets. Even slots authorize off, odd on.
int spend_ticket(int op, const unsigned char *ticket) {
  unsigned char digest[32];
  if ((op != 5 && op != 6) || mbedtls_sha256(ticket, 32, digest, 0))
    return 0;
  for (unsigned i = op - 5; i < 32; i += 2) {
    uint32_t bit = 1u << i;
    if (!(spent & bit) && !mbedtls_ct_memcmp(digest, hashes[i], 32)) {
      spent |= bit;
      return 1;
    }
  }
  return 0;
}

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
