/*
 * ESP32-C3 onboard LED blink (ESP-IDF)
 *
 * Build & flash (in ESP-IDF PowerShell env):
 *   cd elec\esp32c3\blink
 *   idf.py set-target esp32c3
 *   idf.py build flash monitor
 *
 * Onboard LED is on GPIO8 on most ESP32-C3 Mini / SuperMini boards.
 * Many of these boards wire the LED active-LOW (GPIO low = LED on).
 */

#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/gpio.h"
#include "esp_log.h"
#include "esp_timer.h"

static const char *TAG = "blink";

/* Onboard LED pin — change if your board differs */
#define BLINK_GPIO          8
/* Set to 1 if your LED lights when GPIO is low */
#define BLINK_LED_ACTIVE_LOW 1
/* Uptime log interval */
#define UPTIME_LOG_MS       5000

static void led_set(int on)
{
    int level = on ? 1 : 0;
#if BLINK_LED_ACTIVE_LOW
    level = !level;
#endif
    gpio_set_level(BLINK_GPIO, level);
}

static void print_uptime(void)
{
    int64_t us = esp_timer_get_time();
    uint32_t total_s = (uint32_t)(us / 1000000ULL);
    ESP_LOGI(TAG, "Uptime: %02u:%02u:%02u",
             total_s / 3600, (total_s / 60) % 60, total_s % 60);
}

void app_main(void)
{
    gpio_config_t io_conf = {
        .pin_bit_mask = 1ULL << BLINK_GPIO,
        .mode = GPIO_MODE_OUTPUT,
        .pull_up_en = GPIO_PULLUP_DISABLE,
        .pull_down_en = GPIO_PULLDOWN_DISABLE,
        .intr_type = GPIO_INTR_DISABLE,
    };
    ESP_ERROR_CHECK(gpio_config(&io_conf));

    ESP_LOGI(TAG, "Blinking LED on GPIO%d (active-%s), 500ms interval; uptime every %ds",
             BLINK_GPIO, BLINK_LED_ACTIVE_LOW ? "low" : "high",
             UPTIME_LOG_MS / 1000);

    int state = 0;
    int64_t next_uptime = UPTIME_LOG_MS * 1000LL;
    while (1) {
        state = !state;
        led_set(state);

        int64_t now = esp_timer_get_time();
        if (now >= next_uptime) {
            print_uptime();
            next_uptime = now + UPTIME_LOG_MS * 1000LL;
        }

        vTaskDelay(pdMS_TO_TICKS(500));
    }
}
