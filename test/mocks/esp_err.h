#pragma once

typedef int esp_err_t;

#ifndef ESP_OK
#define ESP_OK 0
#endif
#ifndef ESP_FAIL
#define ESP_FAIL -1
#endif
#ifndef ESP_ERR_NVS_NOT_FOUND
#define ESP_ERR_NVS_NOT_FOUND 0x1102
#endif
#ifndef ESP_ERR_NVS_TYPE_MISMATCH
#define ESP_ERR_NVS_TYPE_MISMATCH 0x1103
#endif

typedef enum {
  ESP_RST_UNKNOWN = 0,
  ESP_RST_POWERON = 1,
  ESP_RST_SW = 3,
} esp_reset_reason_t;

inline esp_reset_reason_t esp_reset_reason() { return ESP_RST_POWERON; }

inline const char *esp_err_to_name(esp_err_t err) {
  return (err == ESP_OK) ? "ESP_OK" : "ESP_ERR";
}
